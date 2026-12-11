//
//  NoteTranslationAppleProvider.swift
//  Primal
//
//  Apple's on-device Translation framework as a note-translation
//  provider, plus the provider-ordering logic shared by all providers.
//
//  API choice: the app is UIKit with a 16.0 deployment target, so every
//  Translation type is gated behind iOS 18 availability. On iOS 18 the
//  only programmatic route to a `TranslationSession` is SwiftUI's
//  `.translationTask` modifier; the direct
//  `TranslationSession(installedSource:target:)` initializer only exists
//  on iOS 26+. We therefore host a minimal, invisible SwiftUI view in a
//  `UIHostingController` attached to the window's root view controller
//  and drive it from `NoteTranslationManager`. A session obtained this
//  way also presents the framework's standard language-download prompt
//  when a pair is supported but not installed yet, which fits the
//  tap-to-translate flow. The hosted view is the single SwiftUI view in
//  the app and renders nothing; it exists only to vend sessions.
//
//  Privacy: the provider receives exactly the masked text the
//  LibreTranslate path receives (entities replaced by markers), and
//  translation happens on-device.
//

import Foundation
import UIKit

#if canImport(Translation)
import SwiftUI
import Translation
#endif

/// A translation provider that can produce a result for masked text.
enum NoteTranslationProviderKind: String, Equatable {
    case appleOnDevice
    case libreTranslate

    /// Stable string used in cache keys so results from different
    /// providers never alias each other.
    var cacheFingerprint: String { rawValue }
}

/// What Apple's Translation framework can do for a language pair on this
/// device right now. Kept free of Translation types so provider-ordering
/// logic is unit-testable on any OS version.
enum AppleTranslationAvailability: Equatable {
    /// iOS < 18, or the framework is not in the build SDK.
    case unavailable
    /// Pair is installed and ready to translate offline.
    case installed
    /// Pair is supported but its language packs need downloading; a
    /// hosted session will ask the user for permission to download.
    case supportedNotInstalled
    /// The framework cannot translate this pair.
    case unsupported
    /// Source language could not be determined confidently; a hosted
    /// session will auto-detect it (and may ask the user to confirm).
    case unknownSource
}

/// Pure provider-ordering logic: which providers to try, in order.
enum NoteTranslationProviderSelector {
    static func orderedKinds(
        preference: NoteTranslationProviderPreference,
        appleAvailability: AppleTranslationAvailability,
        hasLibreEndpoint: Bool,
        sourceLanguageCode: String?,
        targetLanguageCode: String
    ) -> [NoteTranslationProviderKind] {
        var kinds: [NoteTranslationProviderKind] = []
        if preference == .automatic {
            // The framework cannot translate a language into itself.
            let sameLanguage = sourceLanguageCode != nil && sourceLanguageCode == targetLanguageCode
            switch appleAvailability {
            case .installed, .supportedNotInstalled, .unknownSource:
                if !sameLanguage { kinds.append(.appleOnDevice) }
            case .unavailable, .unsupported:
                break
            }
        }
        if hasLibreEndpoint {
            kinds.append(.libreTranslate)
        }
        return kinds
    }
}

/// One provider attempt: translate masked text, returning the provider's
/// raw (still masked) result.
struct NoteTranslationAttempt {
    let kind: NoteTranslationProviderKind
    let run: () async throws -> NoteTranslationResult
}

/// Runs provider attempts in order, restoring masked entities after each
/// one. A provider that throws — or whose output lost a marker — falls
/// through to the next provider; only when every attempt fails does the
/// error propagate, so callers can show the graceful-failure state.
enum NoteTranslationProviderRunner {
    static func firstSuccess(
        attempts: [NoteTranslationAttempt],
        masked: NoteTranslationMaskedText
    ) async throws -> (kind: NoteTranslationProviderKind, result: NoteTranslationResult) {
        var lastError: Error = NoteTranslationError.notConfigured
        for attempt in attempts {
            do {
                let providerResult = try await attempt.run()
                let restored = try NoteTranslationMasking.restore(
                    translated: providerResult.text, masked: masked
                )
                let result = NoteTranslationResult(
                    text: restored, sourceLanguage: providerResult.sourceLanguage
                )
                return (attempt.kind, result)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }
}

/// Apple's on-device translation provider (iOS 18+).
enum AppleNoteTranslationProvider {

    /// True when this OS can vend on-device translation sessions.
    static var isOSSupported: Bool {
        #if canImport(Translation)
        if #available(iOS 18.0, *) { return true }
        return false
        #else
        return false
        #endif
    }

    /// Checks what the framework can do for this pair. With a known
    /// source language this is an exact pair check; without one, the
    /// framework detects the source from the sample text.
    static func availability(
        sourceLanguageCode: String?,
        targetLanguageCode: String,
        sampleText: String
    ) async -> AppleTranslationAvailability {
        #if canImport(Translation)
        guard #available(iOS 18.0, *) else { return .unavailable }
        let target = Locale.Language(
            identifier: NoteTranslationLanguage.appleIdentifier(forCode: targetLanguageCode)
        )
        let availability = LanguageAvailability()
        let status: LanguageAvailability.Status
        if let sourceLanguageCode {
            if sourceLanguageCode == targetLanguageCode { return .unsupported }
            let source = Locale.Language(
                identifier: NoteTranslationLanguage.appleIdentifier(forCode: sourceLanguageCode)
            )
            status = await availability.status(from: source, to: target)
        } else {
            do {
                status = try await availability.status(for: sampleText, to: target)
            } catch {
                return .unknownSource
            }
        }
        switch status {
        case .installed: return .installed
        case .supported: return .supportedNotInstalled
        case .unsupported: return .unsupported
        @unknown default: return .unsupported
        }
        #else
        return .unavailable
        #endif
    }

    /// Translates masked text on-device. Throws when the framework
    /// cannot run (unsupported pair, user declines a language download,
    /// no window to host the session in, timeout), so the caller can
    /// fall back to the next provider.
    static func translate(
        text: String,
        sourceLanguageCode: String?,
        targetLanguageCode: String
    ) async throws -> NoteTranslationResult {
        #if canImport(Translation)
        guard #available(iOS 18.0, *) else {
            throw NoteTranslationError.onDeviceUnavailable
        }
        let source = sourceLanguageCode.map {
            Locale.Language(identifier: NoteTranslationLanguage.appleIdentifier(forCode: $0))
        }
        let target = Locale.Language(
            identifier: NoteTranslationLanguage.appleIdentifier(forCode: targetLanguageCode)
        )
        return try await AppleTranslationHost.instance.translate(
            text: text, source: source, target: target
        )
        #else
        throw NoteTranslationError.onDeviceUnavailable
        #endif
    }
}

#if canImport(Translation)

/// Serializes on-device translation requests through a single hosted
/// SwiftUI view. Requests run one at a time so language-download prompts
/// can never stack up, and a stuck session times out into the fallback
/// provider instead of leaving a note spinning forever.
@available(iOS 18.0, *)
@MainActor
final class AppleTranslationHost {
    static let instance = AppleTranslationHost()

    private let model = AppleTranslationHostModel()
    private var hostingController: UIHostingController<AppleTranslationHostView>?
    private var tail: Task<Void, Never>?

    /// Generous bound: a first translation for a pair may wait on the
    /// user approving a language download plus the download itself.
    private static let timeout: Duration = .seconds(180)

    private init() {}

    func translate(
        text: String,
        source: Locale.Language?,
        target: Locale.Language
    ) async throws -> NoteTranslationResult {
        // Chain onto the previous request so only one session (and at
        // most one download prompt) is ever active.
        let previous = tail
        let job = Task<NoteTranslationResult, Error> {
            await previous?.value
            return try await self.perform(text: text, source: source, target: target)
        }
        tail = Task { _ = try? await job.value }
        return try await job.value
    }

    private func perform(
        text: String,
        source: Locale.Language?,
        target: Locale.Language
    ) async throws -> NoteTranslationResult {
        guard ensureHostAttached() else {
            throw NoteTranslationError.onDeviceUnavailable
        }
        let jobID = UUID()
        return try await withCheckedThrowingContinuation { continuation in
            model.enqueue(
                jobID: jobID, text: text, source: source, target: target,
                continuation: continuation
            )
            Task { @MainActor in
                try? await Task.sleep(for: Self.timeout)
                self.model.expire(jobID: jobID)
            }
        }
    }

    /// Attaches the invisible hosting controller to the key window's
    /// root view controller (stable across navigation) if it is not
    /// already in a window hierarchy. Returns false when there is no
    /// window to host in (e.g. the app is not foreground-active).
    private func ensureHostAttached() -> Bool {
        if let hostingController, hostingController.view.window != nil {
            return true
        }
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive })?
            .windows.first(where: { $0.isKeyWindow })
        guard let window, let root = window.rootViewController else { return false }

        let host = hostingController ?? UIHostingController(
            rootView: AppleTranslationHostView(model: model)
        )
        hostingController = host
        host.view.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        host.view.alpha = 0.01
        host.view.isUserInteractionEnabled = false
        host.view.isAccessibilityElement = false
        root.addChild(host)
        root.view.addSubview(host.view)
        root.view.sendSubviewToBack(host.view)
        host.didMove(toParent: root)
        return true
    }
}

/// State shared between `AppleTranslationHost` and its SwiftUI view.
/// All access is main-actor confined.
@available(iOS 18.0, *)
@MainActor
final class AppleTranslationHostModel: ObservableObject {
    @Published var configuration: TranslationSession.Configuration?

    private var pendingJobID: UUID?
    private var pendingText: String?
    private var continuation: CheckedContinuation<NoteTranslationResult, Error>?
    private var lastSourceIdentifier: String?
    private var lastTargetIdentifier: String?

    func enqueue(
        jobID: UUID,
        text: String,
        source: Locale.Language?,
        target: Locale.Language,
        continuation: CheckedContinuation<NoteTranslationResult, Error>
    ) {
        pendingJobID = jobID
        pendingText = text
        self.continuation = continuation
        let sourceIdentifier = source?.minimalIdentifier
        let targetIdentifier = target.minimalIdentifier
        // Setting the configuration triggers the hosting view's
        // translationTask; if the view has not appeared yet (first job
        // after attaching), the task runs on appear with this
        // configuration. Re-running the same pair goes through
        // invalidate(), per the framework's documented pattern.
        if configuration == nil
            || lastSourceIdentifier != sourceIdentifier
            || lastTargetIdentifier != targetIdentifier {
            configuration = TranslationSession.Configuration(
                source: source, target: target
            )
        } else if var current = configuration {
            // invalidate() is mutating and bumps the configuration
            // version, which re-runs the translationTask closure.
            current.invalidate()
            configuration = current
        }
        lastSourceIdentifier = sourceIdentifier
        lastTargetIdentifier = targetIdentifier
    }

    /// Called by the SwiftUI `translationTask` closure with a live
    /// session. `translate(_:)` shows the framework's download prompt
    /// itself when the pair is supported but not installed.
    func perform(session: TranslationSession) async {
        guard let jobID = pendingJobID, let text = pendingText else { return }
        do {
            let response = try await session.translate(text)
            let result = NoteTranslationResult(
                text: response.targetText,
                sourceLanguage: NoteTranslationLanguage.code(
                    forAppleIdentifier: response.sourceLanguage.minimalIdentifier
                )
            )
            complete(jobID: jobID, with: .success(result))
        } catch {
            complete(jobID: jobID, with: .failure(error))
        }
    }

    func expire(jobID: UUID) {
        complete(jobID: jobID, with: .failure(NoteTranslationError.onDeviceUnavailable))
    }

    private func complete(jobID: UUID, with result: Result<NoteTranslationResult, Error>) {
        guard pendingJobID == jobID, let continuation else { return }
        pendingJobID = nil
        pendingText = nil
        self.continuation = nil
        continuation.resume(with: result)
    }
}

/// Invisible SwiftUI host whose only job is to vend `TranslationSession`
/// instances via `.translationTask`. Renders nothing.
@available(iOS 18.0, *)
struct AppleTranslationHostView: View {
    @ObservedObject var model: AppleTranslationHostModel

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .translationTask(model.configuration) { session in
                await model.perform(session: session)
            }
    }
}

#endif

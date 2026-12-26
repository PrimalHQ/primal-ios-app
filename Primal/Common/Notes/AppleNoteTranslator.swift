//
//  AppleNoteTranslator.swift
//  Primal

import UIKit

#if canImport(Translation)
import SwiftUI
import Translation
#endif

// On-device translation through Apple's Translation framework.
// On iOS 18 a TranslationSession only comes from SwiftUI's translationTask,
// so a tiny hidden hosting controller is attached to the root view controller.
final class AppleNoteTranslator {
    static let shared = AppleNoteTranslator()
    
    static var isAvailable: Bool {
        #if canImport(Translation)
        if #available(iOS 18.0, *) { return true }
        #endif
        return false
    }
    
    private init() {}
    
    @available(iOS 18.0, *)
    func translate(_ text: String, source: String?, target: String) async throws -> NoteTranslationResult {
        #if canImport(Translation)
        return try await AppleTranslationHost.shared.translate(text, source: source, target: target)
        #else
        throw NoteTranslationError.failed
        #endif
    }
}

#if canImport(Translation)

@available(iOS 18.0, *)
@MainActor
final class AppleTranslationHost {
    static let shared = AppleTranslationHost()
    
    private let model = AppleTranslationHostModel()
    private var hostingController: UIHostingController<AppleTranslationHostView>?
    
    private init() {}
    
    func translate(_ text: String, source: String?, target: String) async throws -> NoteTranslationResult {
        attachIfNeeded()
        guard hostingController != nil else { throw NoteTranslationError.failed }
        return try await model.translate(text, source: source, target: target)
    }
    
    private func attachIfNeeded() {
        if let hostingController, hostingController.parent != nil { return }
        
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
        guard let root = window?.rootViewController else { return }
        
        let controller = UIHostingController(rootView: AppleTranslationHostView(model: model))
        controller.view.backgroundColor = .clear
        controller.view.isUserInteractionEnabled = false
        controller.view.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        controller.view.alpha = 0.02
        
        root.addChild(controller)
        root.view.addSubview(controller.view)
        controller.didMove(toParent: root)
        hostingController = controller
    }
}

@available(iOS 18.0, *)
@MainActor
final class AppleTranslationHostModel: ObservableObject {
    struct Job {
        let id: UUID
        let text: String
        let source: String?
        let target: String
        let continuation: CheckedContinuation<NoteTranslationResult, Error>
    }
    
    @Published var configuration: TranslationSession.Configuration?
    
    private var queue: [Job] = []
    private var current: Job?
    private var lastSource: String?
    private var lastTarget: String?
    
    func translate(_ text: String, source: String?, target: String) async throws -> NoteTranslationResult {
        let id = UUID()
        return try await withCheckedThrowingContinuation { continuation in
            queue.append(Job(id: id, text: text, source: source, target: target, continuation: continuation))
            
            if current == nil, queue.count == 1 {
                startNext()
            }
            
            // Don't hang forever if the session never calls back (e.g. download prompt dismissed)
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 45_000_000_000)
                self?.expire(id)
            }
        }
    }
    
    func perform(session: TranslationSession) async {
        guard let job = current else { return }
        
        do {
            let response = try await session.translate(job.text)
            finish(job.id, .success(NoteTranslationResult(
                text: response.targetText,
                sourceLanguage: NoteTranslationProviders.baseCode(response.sourceLanguage.minimalIdentifier)
            )))
        } catch {
            finish(job.id, .failure(error))
        }
    }
    
    private func expire(_ id: UUID) {
        if current?.id == id {
            finish(id, .failure(NoteTranslationError.failed))
        } else if let index = queue.firstIndex(where: { $0.id == id }) {
            let job = queue.remove(at: index)
            job.continuation.resume(throwing: NoteTranslationError.failed)
        }
    }
    
    private func finish(_ id: UUID, _ result: Result<NoteTranslationResult, Error>) {
        guard let job = current, job.id == id else { return }
        current = nil
        job.continuation.resume(with: result)
        startNext()
    }
    
    private func startNext() {
        guard current == nil, !queue.isEmpty else { return }
        current = queue.removeFirst()
        guard let job = current else { return }
        
        let source = job.source.map { Locale.Language(identifier: $0) }
        let target = Locale.Language(identifier: job.target)
        
        // Same pair as last time needs invalidate() to run the task again
        if configuration != nil, lastSource == job.source, lastTarget == job.target, var current = configuration {
            current.invalidate()
            configuration = current
        } else {
            configuration = .init(source: source, target: target)
        }
        lastSource = job.source
        lastTarget = job.target
    }
}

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

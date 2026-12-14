import AppKit
import SwiftUI

@main
@MainActor
struct ThoughtBoardMacApp: App {
    @State private var session: BoardSyncSession?
    @State private var failure: String?
    @State private var copyVerificationURL: URL?

    var body: some Scene {
        WindowGroup("小念头") {
            Group {
                if let session {
                    MacBoardView(repository: session.repository, sync: session, copyText: copy)
                } else if let failure {
                    ContentUnavailableView {
                        Label("没能打开本机数据", systemImage: "tray")
                    } description: { Text(failure) } actions: { Button("重试", action: open) }
                } else {
                    ProgressView("正在打开…")
                }
            }
            .frame(minWidth: 770, minHeight: 500)
            .task { if session == nil && failure == nil { open() } }
        }
        .defaultSize(width: 1020, height: 630)
        // 让 ⌘N 新建念头，避免两个编辑窗口同时写同一条本机草稿。
        .commands { CommandGroup(replacing: .newItem) {} }
    }

    /// 调试样本使用独立的数据库入口，普通启动只打开 Mac 自己的库。
    private func open() {
        do {
            var storeURL: URL?
#if DEBUG
            let environment = ProcessInfo.processInfo.environment
            if let path = environment["THOUGHT_BOARD_MAC_TEST_STORE"], path.hasPrefix("/") {
                storeURL = URL(fileURLWithPath: path)
                if environment["THOUGHT_BOARD_MAC_TEST_COPY"] == "1" {
                    copyVerificationURL = storeURL?.deletingLastPathComponent().appending(path: "copy-proof.txt")
                }
            }
#endif
            let repository = try BoardRepository(container: BoardRepository.makeContainer(storeURL: storeURL))
#if DEBUG
            if storeURL != nil, ProcessInfo.processInfo.environment["THOUGHT_BOARD_MAC_SAMPLE"] == "1",
               repository.syncSnapshot.isEmpty {
                try seed(repository)
            }
#endif
            session = BoardSyncSession(repository: repository, host: true, persistsPairing: storeURL == nil)
            failure = nil
        } catch { failure = error.localizedDescription }
    }

    /// 正常运行使用系统剪贴板，隔离界面测试只记录写给剪贴板的样本文字。
    private func copy(_ text: String) throws {
#if DEBUG
        if let copyVerificationURL {
            try text.write(to: copyVerificationURL, atomically: true, encoding: .utf8)
            return
        }
#endif
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "没能写入剪贴板。"])
        }
    }

#if DEBUG
    private func seed(_ repository: BoardRepository) throws {
        let study = try repository.createProject(name: "书房改造", colorToken: "terracotta")
        let walk = try repository.createProject(name: "散步笔记", colorToken: "sage")
        _ = try repository.createProject(name: "周末清单", colorToken: "slate")
        try repository.createIdea(text: "台灯选暖一点的\n傍晚只开一盏台灯，桌面亮就够了。", source: .typed, projectID: study.id)
        try repository.createIdea(text: "窗边留一块写字的地方\n\n下午的光从左边照进来。把书桌往窗边挪一点，空出伸手就能翻书的位置。",
                                  source: .speech, projectID: study.id)
        let removed = try repository.createIdea(text: "旧椅子先收起来", source: .typed, projectID: study.id)
        try repository.softDeleteIdea(removed.id)
        try repository.createIdea(text: "绕河边走回去", source: .typed, projectID: walk.id)
        try repository.createIdea(text: "想试试自己烤面包", source: .typed, projectID: nil)
    }
#endif
}

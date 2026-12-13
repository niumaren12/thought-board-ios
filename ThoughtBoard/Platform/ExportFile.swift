import SwiftUI
import UniformTypeIdentifiers

struct BoardExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let data: Data

    /// 将生成的 JSON 交给系统文件导出器。
    init(data: Data) {
        self.data = data
    }

    /// 满足系统文档协议，编辑界面没有导入入口。
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    /// 让系统负责保存到用户选择的位置，应用不额外创建常驻导出副本。
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

import Foundation
import CryptoKit
import AVFoundation

struct ImportError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message=message }
}
final class ImportControl: @unchecked Sendable {
    private let lock=NSLock()
    private var stopped=false
    private var last: TimeInterval=0
    var report: @Sendable (Double,String)->Void
    init(report: @escaping @Sendable (Double,String)->Void) { self.report=report }
    func cancel() { lock.lock(); stopped=true; lock.unlock() }
    var cancelled: Bool { lock.lock(); defer{lock.unlock()}; return stopped }
    func update(_ progress: Double,_ message: String) {
        lock.lock()
        let now=Date().timeIntervalSince1970
        if now-last<0.12 && progress<1 { lock.unlock();return }
        last=now;lock.unlock()
        report(min(1,max(0,progress)),message)
    }
    func check() throws { if cancelled { throw ImportError("取り込みをキャンセルしました") } }
}
private final class ArchiveContext {
    let control: ImportControl
    let size: Int64
    init(_ control: ImportControl,_ size: Int64) { self.control=control; self.size=size }
}
private let extractionProgress: @convention(c) (UnsafeMutableRawPointer?,Int64,Int64)->Int32 = { p,bytes,offset in
    guard let p=p else{return 1}
    let c=Unmanaged<ArchiveContext>.fromOpaque(p).takeUnretainedValue()
    c.control.update(0.1+0.65*min(1,Double(offset)/Double(max(c.size,1))),"解凍中 · "+byteText(bytes))
    return c.control.cancelled ? 1 : 0
}
struct ImportResult {
    var work: Work
    var files: [MediaFile]
    var staging: URL
    var original: URL
    var isArchive: Bool
}
enum Importer {
    static let fm=FileManager.default
    static func digest(_ url: URL, control: ImportControl) throws -> String {
        let h=try FileHandle(forReadingFrom:url)
        defer { try? h.close() }
        var sha=SHA256()
        while let data=try h.read(upToCount:1024*1024), !data.isEmpty {
            try control.check(); sha.update(data:data)
        }
        return sha.finalize().map{String(format:"%02x",$0)}.joined()
    }
    static func freeBytes(_ url: URL) -> Int64 {
        if let values=try? url.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]), let n=values.volumeAvailableCapacityForImportantUsage { return n }
        let attrs=try? fm.attributesOfFileSystem(forPath:url.path)
        return (attrs?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
    }
    static func copyTree(_ from: URL,_ to: URL,_ control: ImportControl) throws {
        try control.check()
        let v=try from.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey,.isRegularFileKey,.fileSizeKey])
        guard v.isSymbolicLink != true else { throw ImportError("シンボリックリンクは取り込めません") }
        if v.isDirectory == true {
            try fm.createDirectory(at:to,withIntermediateDirectories:true)
            for u in try fm.contentsOfDirectory(at:from,includingPropertiesForKeys:nil) { try copyTree(u,to.appendingPathComponent(u.lastPathComponent),control) }
        } else if v.isRegularFile == true {
            guard Int64(v.fileSize ?? 0) < freeBytes(to.deletingLastPathComponent())-64*1024*1024 else {throw ImportError("空き容量が不足しています")}
            let h=try FileHandle(forReadingFrom:from); defer{try? h.close()}
            guard fm.createFile(atPath:to.path,contents:nil) else{throw ImportError("保存できません")}
            let out=try FileHandle(forWritingTo:to); defer{try? out.close()}
            while let chunk=try h.read(upToCount:1024*1024), !chunk.isEmpty {try control.check();try out.write(contentsOf:chunk)}
            try out.synchronize()
        } else { throw ImportError("特殊ファイルは非対応です") }
    }
    static func prepare(_ source: URL, root: URL, control: ImportControl) throws -> ImportResult {
        let accessed=source.startAccessingSecurityScopedResource()
        defer {if accessed {source.stopAccessingSecurityScopedResource()}}
        var work=Work(title:source.deletingPathExtension().lastPathComponent)
        let staging=root.appendingPathComponent(".import-"+work.id.uuidString,isDirectory:true)
        try fm.createDirectory(at:staging,withIntermediateDirectories:true)
        do {
            let ext=source.pathExtension.lowercased()
            let sourceValues=try source.resourceValues(forKeys:[.isDirectoryKey,.fileSizeKey,.isSymbolicLinkKey])
            guard sourceValues.isSymbolicLink != true else {throw ImportError("リンクは取り込めません")}
            let isArchive=sourceValues.isDirectory != true && ["zip","rar","7z"].contains(ext)
            if sourceValues.isDirectory == true {work.title=source.lastPathComponent}
            control.update(0.02,"取り込み準備中")
            if isArchive {
                work.sourceDigest=try digest(source,control:control)
                let cap=freeBytes(staging)-128*1024*1024
                guard cap>0 else{throw ImportError("空き容量が不足しています")}
                let ctx=ArchiveContext(control,Int64(sourceValues.fileSize ?? 1))
                var message=[CChar](repeating:0,count:2048)
                let r=source.path.withCString {src in staging.path.withCString {dst in
                    loop_extract(src,dst,cap,extractionProgress,Unmanaged.passUnretained(ctx).toOpaque(),&message,2048)
                }}
                guard r==0 else {throw ImportError(String(cString:message))}
            } else if sourceValues.isDirectory == true {
                for u in try fm.contentsOfDirectory(at:source,includingPropertiesForKeys:nil) {try copyTree(u,staging.appendingPathComponent(u.lastPathComponent),control)}
            } else {
                try copyTree(source,staging.appendingPathComponent(source.lastPathComponent),control)
            }
            try control.check()
            control.update(0.76,"ファイルを照合中")
            guard let list=fm.enumerator(at:staging,includingPropertiesForKeys:[.isDirectoryKey,.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey]) else{throw ImportError("一覧を読み取れません")}
            var files:[MediaFile]=[]
            for case let url as URL in list {
                try control.check()
                let path=String(url.path.dropFirst(staging.path.count+1))
                let v=try url.resourceValues(forKeys:[.isDirectoryKey,.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey])
                if v.isDirectory == true {work.folders.append(path);continue}
                guard v.isRegularFile == true && v.isSymbolicLink != true else {throw ImportError("特殊ファイルを検出しました")}
                var f=MediaFile(workID:work.id,path:path,bytes:Int64(v.fileSize ?? 0),digest:try digest(url,control:control))
                // Duration is resolved lazily during playback; no full decode is necessary.
                f.duration=0
                files.append(f)
            }
            guard !files.isEmpty else{throw ImportError("圧縮ファイルにデータがありません")}
            var sha=SHA256()
            for f in files.sorted(by:{$0.path<$1.path}) {
                sha.update(data:Data(f.path.utf8));sha.update(data:Data([0]));sha.update(data:Data(f.digest.utf8));sha.update(data:Data([0]))
            }
            work.fingerprint=sha.finalize().map{String(format:"%02x",$0)}.joined()
            let images=files.filter{$0.kind == .image}.sorted{natural($0.path,$1.path)}
            work.coverID=images.first(where:{["cover","folder","jacket","package","表紙","ジャケット"].contains(($0.name as NSString).deletingPathExtension.lowercased())})?.id ?? images.first?.id
            control.update(0.98,"登録中")
            return ImportResult(work:work,files:files,staging:staging,original:source,isArchive:isArchive)
        } catch {try? fm.removeItem(at:staging);throw error}
    }
    static func deleteOriginal(_ url: URL, expectedDigest: String?) -> Bool {
        // Only delete the exact selected archive; no directory or arbitrary file removal.
        guard let expectedDigest=expectedDigest,["zip","rar","7z"].contains(url.pathExtension.lowercased()) else{return false}
        let scoped=url.startAccessingSecurityScopedResource()
        defer{if scoped{url.stopAccessingSecurityScopedResource()}}
        let control=ImportControl{_,_ in}
        guard (try? digest(url,control:control))==expectedDigest else{return false}
        var coordinationError: NSError?
        var removed=false
        NSFileCoordinator().coordinate(writingItemAt:url,options:.forDeleting,error:&coordinationError) { u in
            do {try fm.removeItem(at:u);removed=true} catch {}
        }
        return removed && coordinationError==nil
    }
}

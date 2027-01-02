import SwiftUI
import AVKit
import AVFoundation
import MediaPlayer
import QuickLook
import WebKit
import UIKit
import ImageIO
import UniformTypeIdentifiers

struct HistoryView:View{
    @EnvironmentObject var s:LoopStore
    @State private var clear=false
    var body:some View{
        List{
            if s.state.history.isEmpty{Text("再生履歴がありません").foregroundStyle(.secondary)}
            ForEach(s.state.history){h in
                Button{s.restoreHistory(h)}label:{
                    VStack(alignment:.leading,spacing:5){
                        Text(h.queue.currentIndex.flatMap{ i in s.file(h.queue.entries[i].trackID)?.name} ?? "再生キュー").lineLimit(2)
                        Text(h.created.formatted(date:.abbreviated,time:.shortened)+" · "+String(h.queue.entries.count)+"件 · "+durationText(h.position)).font(.caption).foregroundStyle(.secondary)
                    }
                }.buttonStyle(.plain)
            }.onDelete{s.state.history.remove(atOffsets:$0);s.save()}
        }.scrollContentBackground(.hidden).background(.black).navigationTitle("履歴")
        .toolbar{Button("消去"){clear=true}.disabled(s.state.history.isEmpty)}
        .confirmationDialog("履歴をすべて削除しますか？",isPresented:$clear){Button("削除",role:.destructive){s.state.history=[];s.save()}}
    }
}
struct SettingsView:View{
    @EnvironmentObject var s:LoopStore
    @EnvironmentObject var t:LoopTranscriptionManager
    @EnvironmentObject var streamText:StreamTranscriptManager
    @State private var chooseFolder=false
    @State private var confirmStorage=false
    @State private var confirmInternal=false
    var body:some View{
        List{
            Section("プライバシー"){
                Toggle("ロック画面の作品情報を隠す",isOn:$s.state.hideMetadata).onChange(of:s.state.hideMetadata){_,_ in s.nowPlaying();s.save()}
                Text("オンの場合は「音声再生中」と表示し、ジャケットを表示しません。").font(.caption).foregroundStyle(.secondary)
            }
            Section("文字起こし"){
                Toggle("再生時に自動文字起こし",isOn:Binding(get:{t.automatic},set:{enabled in
                    t.setAutomatic(enabled)
                    if enabled,s.playing,let id=s.current?.id{t.playbackStarted(id)}
                })).disabled(!t.available)
                Toggle("左右を個別に認識",isOn:Binding(get:{t.separateChannels},set:{t.setSeparateChannels($0)}))
                    .disabled(!t.canChangeMode)
                NavigationLink{TranscriptListView()}label:{Label("文字起こし・JSON",systemImage:"waveform")}
                Text("左右別々に認識し、同時の発話も残します。オフにすると従来の通常認識の結果を表示します。").font(.caption).foregroundStyle(.secondary)
                Text("日本語を端末内で解析。初回のみ認識モデルの通信が必要です。画面ロック中は処理が停止する場合があります。").font(.caption).foregroundStyle(.secondary)
                if t.activeID != nil {
                    VStack(alignment:.leading,spacing:5){
                        Text(t.phase).font(.caption)
                        Text(t.activeName).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        if let p=t.progress{ProgressView(value:p).tint(.white)}else{ProgressView().tint(.white)}
                    }
                }
                if let error=t.storageError{Text(error).font(.caption).foregroundStyle(.orange)}
            }
            Section("DLsite文字起こし"){
                Toggle("再生時に自動文字起こし",isOn:Binding(get:{streamText.automatic},set:{streamText.setAutomatic($0)}))
                    .disabled(!streamText.available)
                Toggle("左右を個別に認識",isOn:Binding(get:{streamText.separateChannels},set:{streamText.setSeparateChannels($0)}))
                    .disabled(streamText.busy)
                NavigationLink{StreamTranscriptListView()}label:{Label("DLsiteの文字起こし・JSON",systemImage:"text.document")}
                Text("次に再生する音声から解析します。初回はモデルの取得が必要です。音声自体は保存しません。").font(.caption).foregroundStyle(.secondary)
                if !streamText.status.isEmpty {Text(streamText.status).font(.caption).foregroundStyle(.secondary)}
                if !streamText.available {Text(streamText.storageError ?? "iOS 26対応ビルドが必要です。").font(.caption).foregroundStyle(.orange)}
            }
            Section("再生画面"){
                if s.miniPlayerHidden && s.current != nil{
                    Button("ミニプレイヤーを再表示"){s.revealMiniPlayer()}
                }
                Text("再生停止中、ミニプレイヤーを左右または下にスワイプして隠せます。再生を開始すると再表示されます。").font(.caption).foregroundStyle(.secondary)
            }
            Section("ストレージ"){
                LabeledContent("保存方式",value:s.externalLibrary ? "外部フォルダ":"アプリ内")
                if s.externalLibrary{LabeledContent("保存フォルダ",value:s.root.lastPathComponent)}
                Button{confirmStorage=true}label:{Label(s.externalLibrary ? "保存先を変更・既存データを開く":"独立した保存フォルダを設定",systemImage:"folder")}
                    .disabled(!s.canChooseStorage)
                if s.externalLibrary{Button("旧アプリ内ライブラリを開く"){confirmInternal=true}.disabled(!s.canChooseStorage)}
                Text("ファイルアプリで、このiPhone内のLOOP以外の専用フォルダを選択します。初回はLOOP Dataを作成し、照合後に切り替えます。既存のLOOP Dataを選ぶと復元できます。元データは削除しません。").font(.caption).foregroundStyle(.secondary)
                if !s.canChooseStorage{Text("処理が終わってから保存先を変更してください。").font(.caption).foregroundStyle(.secondary)}
                LabeledContent("ライブラリ",value:byteText(s.totalBytes))
                LabeledContent("端末の空き容量（目安）",value:byteText(Importer.freeBytes(s.root)))
                ForEach(s.state.works.sorted{s.bytes($0.id)>s.bytes($1.id)}){w in LabeledContent(w.title,value:byteText(s.bytes(w.id)))}
            }
            Section("取り込み"){
                LabeledContent("ZIP・RAR・7z",value:"自動解凍")
                LabeledContent("元の圧縮ファイル",value:"成功後に削除")
                Text("ファイル提供元が削除を許可しない場合は元ファイルが残ります。暗号化・分割圧縮は非対応。").font(.caption).foregroundStyle(.secondary)
            }
            Section("アプリ情報"){LabeledContent("バージョン",value:"0.8.1 左右個別認識");LabeledContent("通信",value:"認識モデル取得・DLsite接続時");Text("通常の再生・文字起こしは端末内で処理します。独立保存先を選んだ場合は、再インストール後も同じフォルダの再選択で復元できます。アプリ内保存はアプリを削除すると失われます。").font(.caption).foregroundStyle(.secondary)}
        }.scrollContentBackground(.hidden).background(.black).navigationTitle("設定")
        .confirmationDialog("独立した保存フォルダを設定",isPresented:$confirmStorage,titleVisibility:.visible){
            Button("フォルダを選択"){chooseFolder=true}
        }message:{Text("新規フォルダへコピーする場合は音声・プレイリスト・文字起こしを照合してから切り替えます。既存のLOOP Dataを選ぶと、そのライブラリを開きます。現在の保存データは削除しません。アプリを削除せず、移行後に終了して開き直してください。")}
        .confirmationDialog("旧アプリ内ライブラリを開きますか？",isPresented:$confirmInternal){
            Button("切り替える"){s.reopenInternalLibrary()}
        }message:{Text("現在の外部フォルダは削除されません。ライブラリは統合されません。")}
        .sheet(isPresented:$chooseFolder){DocumentPicker(folders:true,single:true){urls in
            chooseFolder=false
            if let folder=urls.first{s.chooseLibraryFolder(folder)}
        }}
    }
}
struct PreviewView:View{
    @EnvironmentObject var s:LoopStore
    @Environment(\.dismiss) private var dismiss
    let file:MediaFile
    @State private var video:AVPlayer?
    @State private var zoom:CGFloat=1
    @State private var image:UIImage?
    @State private var text:String?
    @State private var galleryID:UUID?
    @State private var galleryZoom:CGFloat=1
    var gallery:[MediaFile]{s.state.files.filter{$0.workID==file.workID && $0.kind == .image}.sorted{natural($0.path,$1.path)}}
    var body:some View{
        NavigationStack{
            Group{
                switch file.kind{
                case .image:
                    TabView(selection:Binding(get:{galleryID ?? file.id},set:{galleryID=$0;galleryZoom=1})){
                        ForEach(gallery){f in ZoomImage(url:s.url(f)).tag(f.id)}
                    }.tabViewStyle(.page(indexDisplayMode:.automatic))
                case .video:
                    if let video=video{VideoPlayer(player:video).ignoresSafeArea(edges:.bottom)}
                    else{ProgressView()}
                case .document:
                    if ["txt","md"].contains((file.name as NSString).pathExtension.lowercased()){ScrollView{Text(text ?? "読み込み中").frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled).padding()}}
                    else if ["html","htm"].contains((file.name as NSString).pathExtension.lowercased()){LocalHTML(url:s.url(file))}
                    else{QuickPreview(url:s.url(file))}
                default:QuickPreview(url:s.url(file))
                }
            }.background(.black).navigationTitle(file.name).navigationBarTitleDisplayMode(.inline).toolbar{Button("閉じる"){dismiss()}}
        }.onAppear{
            if file.kind == .video{s.pause();let p=AVPlayer(url:s.url(file));video=p;p.seek(to:CMTime(seconds:file.position,preferredTimescale:600));p.play()}
            if file.kind == .document && ["txt","md"].contains((file.name as NSString).pathExtension.lowercased()){
                if file.bytes>8*1024*1024{text="ファイルが大きすぎます。";return}
                let data=try? Data(contentsOf:s.url(file))
                text=data.flatMap{String(data:$0,encoding:.utf8) ?? String(data:$0,encoding:.shiftJIS) ?? String(data:$0,encoding:.utf16)} ?? "テキストを読み取れません"
            }
        }.onDisappear{if let v=video{v.pause();if let i=s.state.files.firstIndex(where:{$0.id==file.id}){let t=v.currentTime().seconds;s.state.files[i].position=t.isFinite ? t:0;s.save()}}}
    }
}
struct ZoomImage:View{
    let url:URL
    @State private var scale:CGFloat=1
    @State private var image:UIImage?
    var body:some View{
        GeometryReader{g in ScrollView([.horizontal,.vertical]){
            if let image=image{Image(uiImage:image).resizable().scaledToFit().frame(width:g.size.width*scale,height:g.size.height*scale).gesture(MagnifyGesture().onChanged{scale=max(1,min(4,$0.magnification))}).onTapGesture(count:2){scale=scale>1 ? 1:2}}
            else{ProgressView().frame(width:g.size.width,height:g.size.height)}
        }}
        .task{
            // Bound image decoding size to avoid loading enormous originals into memory.
            if let src=CGImageSourceCreateWithURL(url as CFURL,nil),let cg=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:2400,kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary){image=UIImage(cgImage:cg)}
        }
    }
}
struct QuickPreview:UIViewControllerRepresentable{
    let url:URL
    func makeCoordinator()->Coordinator{Coordinator(url)}
    func makeUIViewController(context:Context)->QLPreviewController{let c=QLPreviewController();c.dataSource=context.coordinator;return c}
    func updateUIViewController(_ c:QLPreviewController,context:Context){}
    class Coordinator:NSObject,QLPreviewControllerDataSource{let url:URL;init(_ url:URL){self.url=url};func numberOfPreviewItems(in controller:QLPreviewController)->Int{1};func previewController(_ controller:QLPreviewController,previewItemAt index:Int)->QLPreviewItem{url as NSURL}}
}
struct LocalHTML:UIViewRepresentable{
    let url:URL
    func makeUIView(context:Context)->WKWebView{
        let c=WKWebViewConfiguration()
        c.defaultWebpagePreferences.allowsContentJavaScript=false
        c.websiteDataStore = .nonPersistent()
        let rules="""
        [{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},
         {"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}]
        """
        let w=WKWebView(frame:.zero,configuration:c);w.navigationDelegate=context.coordinator
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier:"loop-offline",encodedContentRuleList:rules){list,_ in
            DispatchQueue.main.async{if let list=list{c.userContentController.add(list);w.loadFileURL(url,allowingReadAccessTo:url.deletingLastPathComponent())}else{w.loadHTMLString("オフライン表示の準備に失敗しました",baseURL:nil)}}
        }
        return w
    }
    func updateUIView(_ view:WKWebView,context:Context){}
    func makeCoordinator()->Coordinator{Coordinator()}
    class Coordinator:NSObject,WKNavigationDelegate{
        func webView(_ webView:WKWebView,decidePolicyFor navigationAction:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){let scheme=navigationAction.request.url?.scheme;decisionHandler(scheme=="file" || scheme=="about" ? .allow:.cancel)}
    }
}

// MARK: - Transcription queue and JSON export

struct TranscriptListView: View {
    @EnvironmentObject private var s: LoopStore
    @EnvironmentObject private var t: LoopTranscriptionManager
    var workID: UUID? = nil
    @State private var batch: TranscriptExportBatch?
    @State private var cleanupFolder: URL?
    @State private var error: String?
    @State private var search = ""
    init(workID: UUID? = nil){self.workID=workID}

    private var allTracks: [MediaFile] {
        s.state.files.filter { f in
            f.kind == .audio && (workID == nil || f.workID == workID)
        }.sorted { a,b in
            if a.workID != b.workID {
                let aa = s.work(a.workID)?.title ?? ""
                let bb = s.work(b.workID)?.title ?? ""
                if aa != bb {return natural(aa,bb)}
            }
            return natural(a.path,b.path)
        }
    }

    private var tracks: [MediaFile] {
        search.isEmpty ? allTracks : allTracks.filter { f in
            f.path.localizedCaseInsensitiveContains(search) ||
            (s.work(f.workID)?.title ?? "").localizedCaseInsensitiveContains(search)
        }
    }
    private var ready: [UUID] {
        allTracks.filter {t.completed.contains($0.id)}.map(\.id)
    }

    var body: some View {
        List {
            Section {
                Toggle("左右を個別に認識",isOn:Binding(get:{t.separateChannels},set:{t.setSeparateChannels($0)}))
                    .disabled(!t.canChangeMode)
                if let active = t.activeID {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(t.phase).font(.subheadline.weight(.semibold))
                        Text(t.activeName).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        if let p = t.progress {
                            ProgressView(value: p).tint(.white)
                            Text("\(Int(p*100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        } else {
                            ProgressView().tint(.white)
                        }
                        Text("待機中 \(t.pending.filter{$0 != active}.count) 件").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    LabeledContent("完了", value: "\(ready.count) / \(allTracks.count)")
                    if !t.pending.isEmpty {Text("待機中 \(t.pending.count) 件").foregroundStyle(.secondary)}
                }
                if let err=t.storageError {Text(err).font(.caption).foregroundStyle(.orange)}
                if !t.available && t.storageError == nil {
                    Text("利用にはiOS 26以降、対応端末、新しいXcodeでのビルドが必要です。").font(.caption).foregroundStyle(.secondary)
                }
                if workID != nil {
                    Button {t.enqueue(allTracks.map(\.id))} label: {
                        Label("作品の未処理音声を解析", systemImage: "waveform")
                    }.disabled(!t.available || allTracks.allSatisfy{t.completed.contains($0.id) || t.pending.contains($0.id)})
                }
                Button {export(ready)} label: {Label("JSONを一括保存（\(ready.count)件）", systemImage: "square.and.arrow.up")}
                    .disabled(ready.isEmpty)
                if !t.pending.isEmpty || t.activeID != nil {
                    Button("解析キューを中止", role: .destructive) {t.stopAll()}
                }
            } footer: {
                Text("解析結果は端末内に保存されます。ファイルを削除すると解析結果も削除されるので、必要なJSONは先に書き出してください。")
            }
            Section("音声") {
                if tracks.isEmpty {Text("音声なし").foregroundStyle(.secondary)}
                ForEach(tracks) { f in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(f.name).font(.subheadline.weight(.medium)).lineLimit(2)
                        if workID == nil {
                            Text(s.work(f.workID)?.title ?? "").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        HStack {
                            if t.completed.contains(f.id) {Label("完了", systemImage: "checkmark.circle.fill").foregroundStyle(.green)}
                            else {Text(t.status(f.id)).foregroundStyle(.secondary)}
                            Spacer()
                            if t.completed.contains(f.id) {
                                Button {export([f.id])} label: {Label("JSON", systemImage: "square.and.arrow.up")}
                                    .buttonStyle(.borderless)
                            } else if !t.pending.contains(f.id) && t.activeID != f.id {
                                Button(t.failures[f.id] == nil ? "解析" : "再試行") {t.enqueue([f.id])}
                                    .buttonStyle(.borderless).disabled(!t.available)
                            }
                        }.font(.caption)
                        if let failure = t.failures[f.id] {
                            Text(failure).font(.caption2).foregroundStyle(.orange)
                        }
                    }.padding(.vertical, 3)
                }
            }
        }
        .scrollContentBackground(.hidden).background(.black)
        .navigationTitle("文字起こし")
        .searchable(text: $search, prompt: "音声名")
        .sheet(item: $batch, onDismiss: {
            if let cleanupFolder {try? FileManager.default.removeItem(at: cleanupFolder)}
            cleanupFolder=nil
        }) { b in
            TranscriptExportPicker(files: b.files){batch=nil}
        }
        .alert("書き出しに失敗しました", isPresented: Binding(get: {error != nil}, set: {if !$0 {error=nil}})) {
            Button("OK") {error=nil}
        } message: {Text(error ?? "")}
    }

    private func export(_ ids: [UUID]) {
        do {
            let result = try t.export(ids)
            cleanupFolder=result.folder
            batch=result
        } catch {
            self.error=error.localizedDescription
        }
    }
}

struct TranscriptExportPicker: UIViewControllerRepresentable {
    let files: [URL]
    let done: () -> Void
    func makeCoordinator() -> Coordinator {Coordinator(done)}
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker=UIDocumentPickerViewController(forExporting: files, asCopy: true)
        picker.delegate=context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    class Coordinator: NSObject, UIDocumentPickerDelegate {
        let done: () -> Void
        init(_ done: @escaping () -> Void){self.done=done}
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]){done()}
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController){done()}
    }
}


// Storage changes are committed only for the next launch. This full-screen
// state prevents playback, edits and imports against the previous root.
struct StorageGateView:View {
    @EnvironmentObject var s:LoopStore
    @State private var picker=false
    @State private var confirmInternal=false
    var body:some View{
        VStack(spacing:18){
            Image(systemName:s.restartRequired ? "checkmark.circle":"folder").font(.system(size:56,weight:.light))
            if s.storageMoving{
                Text("ライブラリを移行中").font(.title2.bold())
                Text(s.migrationMessage).font(.subheadline).foregroundStyle(.secondary)
                ProgressView(value:s.migrationProgress).tint(.white)
                Text("元データはそのまま残します。アプリを開いたままお待ちください。").font(.footnote).foregroundStyle(.secondary)
                Button("中止",role:.destructive){s.cancelMigration()}
            }else if s.restartRequired{
                Text("保存先の設定が完了しました").font(.title2.bold())
                Text("LOOPをアプリスイッチャーから終了し、もう一度開いてください。アプリ自体は削除しないでください。").foregroundStyle(.secondary)
            }else{
                Text("保存先を確認してください").font(.title2.bold())
                Text(s.storageProblem ?? "保存フォルダを開けません。").font(.subheadline).foregroundStyle(.secondary)
                Button("保存フォルダを再選択"){picker=true}.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                Button("旧アプリ内ライブラリを開く"){confirmInternal=true}.buttonStyle(.bordered)
                Text("空のライブラリで自動上書きすることはありません。").font(.caption).foregroundStyle(.secondary)
            }
        }.multilineTextAlignment(.center).padding(28).frame(maxWidth:.infinity,maxHeight:.infinity).background(.black)
        .sheet(isPresented:$picker){DocumentPicker(folders:true,single:true){urls in
            picker=false
            if let folder=urls.first{s.chooseLibraryFolder(folder)}
        }}
        .confirmationDialog("旧アプリ内ライブラリに切り替えますか？",isPresented:$confirmInternal){
            Button("切り替える"){s.reopenInternalLibrary()}
        }message:{Text("外部フォルダは削除しません。")}
    }
}

// MARK: - DLsite Play 購入作品リスト（非公式・読み取り専用の接続試験）
// Public interoperability reference:
// https://dlsite-async.readthedocs.io/en/latest/reference.html (purchase enumeration)
// https://greasyfork.org/scripts/608572/code (Play v4 metadata routes)
// Only first-party authentication and purchase metadata are used. No protected media,
// account updates, credentials extraction, cookie exports, or automatic retries.

private enum LOOPDLsiteHost {
    static let play = URL(string:"https://play.dlsite.com/")!
    static func host(_ host:String, belongsTo domain:String)->Bool {
        host == domain || host.hasSuffix("."+domain)
    }
    static func isPlay(_ url:URL?)->Bool {
        guard let url, url.scheme == "https", url.host?.lowercased() == "play.dlsite.com",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else {return false}
        return true
    }
    static func loginNavigation(_ url:URL?)->Bool {
        guard let url, url.scheme == "https", let h=url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else{return false}
        return host(h,belongsTo:"dlsite.com") || host(h,belongsTo:"dlsite.jp") || host(h,belongsTo:"vivion.jp")
    }
    static func cover(_ text:String?)->URL? {
        guard let text, let url=URL(string:text,relativeTo:play)?.absoluteURL,
              url.scheme=="https",let h=url.host?.lowercased(),
              url.user==nil,url.password==nil,url.port==nil || url.port==443,
              url.query == nil, url.fragment == nil,
              ["jpg","jpeg","png","webp","avif","gif"].contains(url.pathExtension.lowercased()),
              host(h,belongsTo:"dlsite.com") || host(h,belongsTo:"dlsite.jp") else{return nil}
        return url
    }
}
struct LOOPDLsiteWork:Identifiable,Decodable {
    let id:String
    let title:String
    let maker:String
    let purchased:String
    let type:String
    let cover:String?
    let metadataAvailable:Bool
}
private struct LOOPDLsiteResult:Decodable {
    let ok:Bool
    let kind:String?
    let status:Int?
    let stage:String?
    let total:Int?
    let items:[LOOPDLsiteWork]?
    let missing:Int?
}
// Playback-only adapter for purchased, browser-playable audio.
// No original archive, offline download, cookie export, or DRM processing.
struct LOOPDLsiteTrack: Identifiable, Equatable {
    let id:String
    let name:String
    let folder:String
    let asset:String
    let seconds:Double?
}
private struct LOOPDLsiteCatalog {
    let revision:String
    let tracks:[LOOPDLsiteTrack]
    static func parse(_ data:Data,workID:String)throws->Self {
        guard data.count<=12_000_000,
              let root=try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let tree=root["tree"] as? [[String:Any]],
              let files=root["playfile"] as? [String:Any] else{throw ImportError("ファイル一覧の応答形式が不明です。")}
        if let returned=root["workno"] as? String,returned != workID {throw ImportError("作品IDが一致しません。")}
        let revision=(root["revision"] as? String) ?? (root["revision"] as? NSNumber)?.stringValue ?? String(Int(Date().timeIntervalSince1970))
        guard !revision.isEmpty,revision.count<=128 else{throw ImportError("作品情報を検証できません。")}
        var tracks=[LOOPDLsiteTrack](),seen=Set<String>(),nodes=0
        func walk(_ entries:[[String:Any]],_ parent:String,_ depth:Int)throws{
            guard depth<=32 else{throw ImportError("フォルダ階層が深すぎます。")}
            for entry in entries {
                nodes+=1
                guard nodes<=25000 else{throw ImportError("ファイル数が多すぎます。")}
                guard let name=entry["name"] as? String, !name.isEmpty,name.count<=1024,
                      !name.contains("/"),!name.contains("\\"),name != ".",name != ".." else{continue}
                let path=parent.isEmpty ? name:parent+"/"+name
                if entry["type"] as? String == "folder" {
                    if let children=entry["children"] as? [[String:Any]]{try walk(children,path,depth+1)}
                    continue
                }
                guard let hash=entry["hashname"] as? String,
                      let file=files[hash] as? [String:Any],file["type"] as? String == "audio" else{continue}
                // Manifest variations: optimized media is under audio or files.
                guard let variants=(file["audio"] as? [String:Any]) ?? (file["files"] as? [String:Any]),
                      let optimized=variants["optimized"] as? [String:Any],
                      let asset=optimized["name"] as? String,
                      asset.range(of:#"^[A-Za-z0-9_.-]{1,240}$"#,options:.regularExpression) != nil,
                      asset != ".",asset != "..",
                      ["mp3","m4a","aac","wav","flac","aif","aiff","caf"].contains((asset as NSString).pathExtension.lowercased()),
                      ["false","0",""].contains(String(describing:optimized["crypt"] ?? "").lowercased()),
                      ["false","0",""].contains(String(describing:optimized["drm"] ?? "").lowercased()),
                      ["false","0",""].contains(String(describing:file["crypt"] ?? "").lowercased()),
                      ["false","0",""].contains(String(describing:file["drm"] ?? "").lowercased()),
                      seen.insert(path).inserted else{continue}
                let d=(optimized["duration"] as? NSNumber)?.doubleValue
                tracks.append(.init(id:path,name:name,folder:parent,asset:asset,seconds:d.flatMap{$0.isFinite && $0>0 ? $0:nil}))
            }
        }
        try walk(tree,"",0)
        return .init(revision:revision,tracks:tracks)
    }
}
private struct LOOPDLsitePlaybackGrant:Decodable {
    let ok:Bool
    let status:Int?
    let stage:String?
    let url:String?
}
private final class LOOPDLsiteManifestDelegate:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void){completionHandler(nil)}
}
private enum LOOPDLsiteAudioNetwork {
    // Only a first-party, exact work path. A different host/path is rejected.
    static func directory(_ workID:String)->String? {
        guard workID.range(of:#"^(RJ|VJ|BJ)[0-9]{6,10}$"#,options:.regularExpression) != nil,
              let number=Int64(workID.dropFirst(2)),number>0,
              let floor=["RJ":"doujin","VJ":"professional","BJ":"books"][String(workID.prefix(2))] else{return nil}
        let rounded=String(((number+999)/1000)*1000)
        let bucket=String(repeating:"0",count:max(0,workID.count-2-rounded.count))+rounded
        return "/content/work/"+floor+"/"+String(workID.prefix(2))+bucket+"/"+workID+"/"
    }
    static func validate(_ raw:String?,workID:String,asset:String?)->URL?{
        guard let raw,raw.count<16000,let url=URL(string:raw),
              url.scheme=="https",url.host=="play.dl.dlsite.com",url.user==nil,url.password==nil,
              url.port==nil || url.port==443,url.fragment==nil,url.query != nil,
              let dir=directory(workID),url.path==dir+(asset.map{"optimized/"+$0} ?? "ziptree.json") else{return nil}
        return url
    }
    static func manifest(_ url:URL)async throws->(Data,Int){
        let config=URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies=false;config.httpCookieStorage=nil;config.urlCache=nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest=20;config.timeoutIntervalForResource=30
        let session=URLSession(configuration:config,delegate:LOOPDLsiteManifestDelegate(),delegateQueue:nil)
        defer{session.finishTasksAndInvalidate()}
        var request=URLRequest(url:url)
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        let (data,response)=try await session.data(for:request)
        guard let http=response as? HTTPURLResponse else{throw ImportError("ファイル一覧の応答が不明です。")}
        return(data,http.statusCode)
    }
}

@MainActor final class LOOPDLsitePreview: NSObject,ObservableObject,WKNavigationDelegate,WKUIDelegate {
    @Published private(set) var works:[LOOPDLsiteWork]=[]
    @Published private(set) var total:Int?
    @Published private(set) var web:WKWebView?
    @Published private(set) var ready=false
    @Published private(set) var syncing=false
    @Published private(set) var connectionDenied=false
    @Published private(set) var message=""
    @Published private(set) var errorMessage:String?
    @Published private(set) var completed=false
    @Published private(set) var audioBusy=false
    @Published private(set) var audioError:String?
    @Published private(set) var catalogID:String?
    @Published private(set) var tracks:[LOOPDLsiteTrack]=[]
    @Published private(set) var currentAudio:LOOPDLsiteTrack?
    @Published private(set) var currentAudioWork:LOOPDLsiteWork?
    @Published private(set) var audioPlaying=false
    @Published private(set) var audioWaiting=false
    @Published private(set) var audioElapsed:Double=0
    @Published private(set) var audioDuration:Double=0
    private(set) var catalogRevision=""
    private var audioGeneration=UUID()
    private var remotePlayer:AVPlayer?
    private var timeObserver:Any?
    private var statusObserver:NSKeyValueObservation?
    private var controlObserver:NSKeyValueObservation?
    private var endObserver:NSObjectProtocol?
    private var failedObserver:NSObjectProtocol?
    private var audioQueue:[LOOPDLsiteTrack]=[]
    private var audioIndex=0
    private weak var localStore:LoopStore?
    private var generation=UUID()
    private var lastSync:Date?
    private let pauseSeconds:TimeInterval=20
    private(set) var lastReceived:Date?
    var canSync:Bool {ready && !syncing && !audioBusy && !connectionDenied}
    var pageHost:String {web?.url?.host ?? "play.dlsite.com"}

    // Nonpersistent WebKit datastore: login cookies remain inside this WebView,
    // in memory. Nothing is copied into URLSession, UserDefaults or the library.
    func startLogin(){
        guard !connectionDenied else{return}
        errorMessage=nil
        if web == nil{
            let config=WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.defaultWebpagePreferences.allowsContentJavaScript=true
            let view=WKWebView(frame:.zero,configuration:config)
            view.navigationDelegate=self
            view.uiDelegate=self
            view.allowsBackForwardNavigationGestures=true
            web=view
            message="DLsite公式ページで本人ログインしてください。"
            view.load(URLRequest(url:LOOPDLsiteHost.play,cachePolicy:.reloadIgnoringLocalCacheData))
        }
    }
    func openPlayHome(){
        guard !syncing && !audioBusy else{return}
        ready=false;errorMessage=nil
        web?.load(URLRequest(url:LOOPDLsiteHost.play,cachePolicy:.reloadIgnoringLocalCacheData))
    }
    func reset(){
        generation=UUID()
        stopAudio()
        audioBusy=false;audioError=nil;catalogID=nil;tracks=[];catalogRevision=""
        web?.stopLoading()
        web?.navigationDelegate=nil
        web?.uiDelegate=nil
        web=nil
        works=[];total=nil;ready=false;syncing=false;completed=false;message="";errorMessage=connectionDenied ? "アクセス制限により、この起動中の試験接続は停止しています。":nil;lastReceived=nil;lastSync=nil
    }

    func webView(_ webView:WKWebView,decidePolicyFor navigationAction:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
        guard LOOPDLsiteHost.loginNavigation(navigationAction.request.url),
              navigationAction.shouldPerformDownload == false else{
            errorMessage="DLsite・viviON以外の画面への移動を中止しました。通常のDLsiteログインを使用してください。"
            decisionHandler(.cancel);return
        }
        // Do not switch pages during an API request. No popup or automatic
        // login flow is started from application JavaScript.
        if (syncing || audioBusy),navigationAction.targetFrame?.isMainFrame != false {decisionHandler(.cancel);return}
        decisionHandler(.allow)
    }
    func webView(_ webView:WKWebView,decidePolicyFor navigationResponse:WKNavigationResponse,
                 decisionHandler:@escaping(WKNavigationResponsePolicy)->Void){
        guard LOOPDLsiteHost.loginNavigation(navigationResponse.response.url),
              navigationResponse.canShowMIMEType else{decisionHandler(.cancel);return}
        if let http=navigationResponse.response as? HTTPURLResponse,
           http.value(forHTTPHeaderField:"Content-Disposition")?.lowercased().contains("attachment")==true{
            decisionHandler(.cancel);return
        }
        decisionHandler(.allow)
    }
    func webView(_ webView:WKWebView,createWebViewWith configuration:WKWebViewConfiguration,
                 for navigationAction:WKNavigationAction,windowFeatures:WKWindowFeatures)->WKWebView?{
        if !syncing && !audioBusy,LOOPDLsiteHost.loginNavigation(navigationAction.request.url){webView.load(navigationAction.request)}
        else{errorMessage="外部の認証画面は開きません。通常のDLsiteログインを使用してください。"}
        return nil
    }
    func webView(_ webView:WKWebView,didStartProvisionalNavigation navigation:WKNavigation!){ready=false}
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){
        ready=LOOPDLsiteHost.isPlay(webView.url)
        if !syncing{message=ready ? "購入ライブラリが表示されたら「一覧を取得」を押してください。":"DLsite公式ページでログインしてください。"}
    }
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error){
        ready=false;errorMessage="公式ページを開けません。通信やログイン状態を確認してください。"
    }
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){
        if (error as NSError).code == NSURLErrorCancelled{return}
        ready=false;errorMessage="ページを読み込めません。通信や認証を確認してください。"
    }
    func sync(onSuccess:@escaping()->Void){
        guard let web,canSync,LOOPDLsiteHost.isPlay(web.url),!web.isLoading else{
            errorMessage="ログイン後、play.dlsite.com の読み込みが完了するまで待ってください。";return
        }
        if let lastSync,Date().timeIntervalSince(lastSync)<pauseSeconds {
            errorMessage="連続接続を避けるため、前回の取得開始から20秒ほど待ってください。";return
        }
        stopAudio();audioError=nil;catalogID=nil;tracks=[];catalogRevision=""
        let token=UUID();generation=token
        lastSync=Date();syncing=true;errorMessage=nil;works=[];total=nil;completed=false;lastReceived=nil;message="購入作品の情報を取得中（最大100件）"
        web.callAsyncJavaScript(Self.purchaseScript,arguments:[:],in:nil,in:.defaultClient){[weak self] result in
            Task{@MainActor in
                guard let self,self.generation==token else{return}
                self.syncing=false
                switch result{
                case .failure:
                    self.errorMessage="連携処理が中断されました。認証や通信状態を確認してください。自動再試行は行いません。"
                case .success(let raw):
                    guard let json=raw as? String,let data=json.data(using:.utf8),
                          let response=try? JSONDecoder().decode(LOOPDLsiteResult.self,from:data) else{
                        self.errorMessage="購入一覧の応答形式が不明です。接続を中止しました。";return
                    }
                    guard response.ok,let entries=response.items,let total=response.total else{
                        if response.status == 401 || response.kind == "login"{
                            self.errorMessage="ログイン状態を確認できません。公式ページでログインしてください。"
                        }else if response.status==403 || response.status==429{
                            self.connectionDenied=true
                            self.errorMessage="アクセスが拒否または制限されました（HTTP "+String(response.status ?? 0)+"）。この起動中は試験接続を停止します。"
                        }else{
                            let stage=response.stage ?? "response"
                            let status=response.status.map{" HTTP "+String($0)} ?? ""
                            self.errorMessage="購入一覧を取得できませんでした（"+stage+status+"）。API仕様変更や通信障害の可能性があります。"
                        }
                        return
                    }
                    // Validate again after crossing from the WebKit process.
                    let valid=entries.filter{$0.id.range(of:#"^(RJ|VJ|BJ)\d{6,10}$"#,options:.regularExpression) != nil}
                    guard total>=0,entries.count<=100,valid.count==entries.count,
                          Set(valid.map(\.id)).count==valid.count,valid.count<=total else{
                        self.errorMessage="購入一覧を検証できませんでした。";return
                    }
                    self.works=valid;self.total=total;self.completed=true;self.lastReceived=Date()
                    let missing=response.missing ?? 0
                    self.message="\(valid.count)件取得"+(missing>0 ? "（\(missing)件は作品詳細なし）":"")
                    onSuccess()
                }
            }
        }
    }
    func attach(_ store:LoopStore){localStore=store}
    var hasRemoteAudio:Bool{currentAudio != nil || (audioBusy && !audioQueue.isEmpty)}
    var canLoadAudio:Bool{ready && !syncing && !audioBusy && !connectionDenied}

    private func reportAudioError(_ stage:String,_ status:Int?=nil){
        if status==401{
            audioError="ログイン期限切れの可能性があります。購入一覧を再取得してください。"
        }else if status==403 || status==429 || status==402{
            connectionDenied=true
            audioError="アクセスが拒否・制限されました（HTTP \(status ?? 0)）。試験接続を停止します。"
            stopAudio()
        }else{
            audioError="\(stage)に失敗しました"+(status.map{"（HTTP \($0)）"} ?? "")+"。自動再試行はしません。"
        }
    }
    // Only request a grant for a work already verified in the purchase list.
    private func sign(_ workID:String,asset:String?,revision:String,generation token:UUID)async throws->URL{
        guard audioGeneration==token,let web,ready,LOOPDLsiteHost.isPlay(web.url),!web.isLoading,
              !connectionDenied,completed,works.contains(where:{$0.id==workID}) else{throw ImportError("公式ログインと購入一覧の取得が必要です。")}
        let raw=try await withCheckedThrowingContinuation{(continuation:CheckedContinuation<Any,Error>) in
            web.callAsyncJavaScript(Self.audioGrantScript,arguments:["workID":workID,"asset":asset ?? "","revision":revision],in:nil,in:.defaultClient){result in
                continuation.resume(with:result)
            }
        }
        guard audioGeneration==token else{throw CancellationError()}
        guard let string=raw as? String,let data=string.data(using:.utf8),
              let grant=try? JSONDecoder().decode(LOOPDLsitePlaybackGrant.self,from:data) else{throw ImportError("再生認証の応答形式が不明です。")}
        guard grant.ok,let url=LOOPDLsiteAudioNetwork.validate(grant.url,workID:workID,asset:asset) else{
            reportAudioError("再生認証",grant.status);throw CancellationError()
        }
        return url
    }
    func loadAudio(_ work:LOOPDLsiteWork){
        guard canLoadAudio,completed,works.contains(where:{$0.id==work.id}) else{return}
        stopAudio()
        let token=UUID();audioGeneration=token
        audioBusy=true;audioError=nil;catalogID=work.id;tracks=[];catalogRevision=""
        Task{@MainActor [weak self] in
            guard let self else{return}
            defer{if self.audioGeneration==token{self.audioBusy=false}}
            do{
                let url=try await self.sign(work.id,asset:nil,revision:String(Int(Date().timeIntervalSince1970)),generation:token)
                let (data,status)=try await LOOPDLsiteAudioNetwork.manifest(url)
                guard self.audioGeneration==token else{return}
                guard status==200 else{self.reportAudioError("ファイル一覧取得",status);return}
                let catalog=try LOOPDLsiteCatalog.parse(data,workID:work.id)
                self.catalogRevision=catalog.revision;self.tracks=catalog.tracks
            }catch is CancellationError{}catch{
                if self.audioGeneration==token{self.audioError="ファイル一覧取得に失敗しました。応答形式・通信・作品の対応状況を確認してください。"}
            }
        }
    }
    func playAudio(_ selection:[LOOPDLsiteTrack],work:LOOPDLsiteWork){
        guard canLoadAudio,catalogID==work.id,!catalogRevision.isEmpty,!selection.isEmpty,
              selection.count<=1000,selection.allSatisfy({tracks.contains($0)}) else{return}
        stopAudio()
        audioQueue=selection;audioIndex=0
        playAudioIndex(0,work:work)
    }
    private func playAudioIndex(_ index:Int,work:LOOPDLsiteWork){
        guard audioQueue.indices.contains(index),canLoadAudio,catalogID==work.id else{return}
        clearRemotePlayer()
        localStore?.pause()
        let track=audioQueue[index],token=UUID();audioGeneration=token
        audioBusy=true;audioError=nil;audioIndex=index
        currentAudio=track;currentAudioWork=work;audioWaiting=true;audioPlaying=false;audioElapsed=0;audioDuration=track.seconds ?? 0
        nowPlaying()
        Task{@MainActor [weak self] in
            guard let self else{return}
            defer{if self.audioGeneration==token{self.audioBusy=false}}
            do{
                let url=try await self.sign(work.id,asset:track.asset,revision:self.catalogRevision,generation:token)
                guard self.audioGeneration==token else{return}
                try AVAudioSession.sharedInstance().setCategory(.playback,mode:.default)
                try AVAudioSession.sharedInstance().setActive(true)
                let item=AVPlayerItem(url:url)
                if let text=self.localStore?.streamTranscription,text.automatic{
                    let target=StreamTranscriptTarget(workID:work.id,workTitle:work.title,path:track.id,name:track.name,revision:self.catalogRevision,asset:track.asset,separateChannels:text.separateChannels)
                    await text.prepare(item:item,target:target)
                    guard self.audioGeneration==token else{return}
                }
                let player=AVPlayer(playerItem:item);self.remotePlayer=player
                self.statusObserver=item.observe(\.status,options:[.initial,.new]){[weak self] _,_ in
                    Task{@MainActor in
                        guard let self,self.audioGeneration==token,let current=self.remotePlayer?.currentItem else{return}
                        if current.status == .failed{self.audioFailed()}
                    }
                }
                self.controlObserver=player.observe(\.timeControlStatus,options:[.initial,.new]){[weak self] _,_ in
                    Task{@MainActor in
                        guard let self,self.audioGeneration==token,let p=self.remotePlayer else{return}
                        self.audioPlaying=p.timeControlStatus == .playing
                        self.audioWaiting=p.timeControlStatus == .waitingToPlayAtSpecifiedRate
                        self.nowPlaying()
                    }
                }
                self.timeObserver=player.addPeriodicTimeObserver(forInterval:CMTime(seconds:0.5,preferredTimescale:600),queue:.main){[weak self] time in
                    Task{@MainActor in
                        guard let self,self.audioGeneration==token,let item=self.remotePlayer?.currentItem else{return}
                        if time.seconds.isFinite{self.audioElapsed=max(0,time.seconds)}
                        let d=item.duration.seconds
                        if d.isFinite && d>0{self.audioDuration=d}
                    }
                }
                self.endObserver=NotificationCenter.default.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:item,queue:.main){[weak self]_ in
                    Task{@MainActor in
                        guard let self,self.audioGeneration==token else{return}
                        self.localStore?.streamTranscription.finish(natural:true,duration:self.audioDuration)
                        self.audioPlaying=false;self.audioWaiting=false;self.nowPlaying()
                        if self.audioQueue.indices.contains(self.audioIndex+1),let work=self.currentAudioWork{
                            self.playAudioIndex(self.audioIndex+1,work:work)
                        }
                    }
                }
                self.failedObserver=NotificationCenter.default.addObserver(forName:.AVPlayerItemFailedToPlayToEndTime,object:item,queue:.main){[weak self]_ in
                    Task{@MainActor in if let self,self.audioGeneration==token{self.audioFailed()}}
                }
                player.play()
            }catch is CancellationError{
                if self.audioGeneration==token{self.audioWaiting=false;self.audioPlaying=false}
            }catch{
                if self.audioGeneration==token{self.audioFailed()}
            }
        }
    }
    private func audioFailed(){
        if let status=remotePlayer?.currentItem?.errorLog()?.events.last?.errorStatusCode,
           [402,403,429].contains(status){
            reportAudioError("ストリーミング再生",status);return
        }
        audioError="ストリーミング再生に失敗しました。認証期限・通信・音声形式を確認し、必要なら作品一覧から選び直してください。"
        clearRemotePlayer()
        audioBusy=false;audioWaiting=false;audioPlaying=false
        nowPlaying()
    }
    private func clearRemotePlayer(){
        remotePlayer?.pause()
        localStore?.streamTranscription.finish(natural:false,duration:audioDuration)
        if let timeObserver {remotePlayer?.removeTimeObserver(timeObserver)}
        timeObserver=nil;statusObserver=nil;controlObserver=nil
        if let endObserver{NotificationCenter.default.removeObserver(endObserver)}
        if let failedObserver{NotificationCenter.default.removeObserver(failedObserver)}
        endObserver=nil;failedObserver=nil
        remotePlayer?.replaceCurrentItem(with:nil);remotePlayer=nil
    }
    func stopAudio(){
        let wasRemote=hasRemoteAudio
        audioGeneration=UUID();clearRemotePlayer()
        audioQueue=[];audioIndex=0;currentAudio=nil;currentAudioWork=nil
        audioBusy=false;audioPlaying=false;audioWaiting=false;audioElapsed=0;audioDuration=0
        if wasRemote{localStore?.nowPlaying()}
    }
    func pauseAudio(){
        if audioBusy && currentAudio != nil{stopAudio();return}
        remotePlayer?.pause();audioPlaying=false;audioWaiting=false;nowPlaying()
    }
    func resumeAudio(){
        guard !audioBusy,!connectionDenied,let player=remotePlayer else{return}
        do{try AVAudioSession.sharedInstance().setCategory(.playback,mode:.default);try AVAudioSession.sharedInstance().setActive(true)
            if audioDuration>0 && audioElapsed>=audioDuration-0.1{
                if let work=currentAudioWork,localStore?.streamTranscription.automatic==true{
                    playAudioIndex(audioIndex,work:work);return
                }
                player.seek(to:.zero)
            }
            player.play()
        }catch{audioFailed()}
    }
    func toggleAudio(){if audioPlaying || audioWaiting{pauseAudio()}else{resumeAudio()}}
    func seekAudio(_ time:Double){
        guard let player=remotePlayer,time.isFinite,audioDuration>0 else{return}
        if localStore?.streamTranscription.activeID != nil && abs(time-audioElapsed)>0.3{
            localStore?.streamTranscription.finish(natural:false,duration:audioDuration)
        }
        audioElapsed=max(0,min(time,audioDuration))
        player.seek(to:CMTime(seconds:audioElapsed,preferredTimescale:600))
        nowPlaying()
    }
    func nextAudio(){
        guard let work=currentAudioWork,!audioBusy else{return}
        if audioQueue.indices.contains(audioIndex+1){playAudioIndex(audioIndex+1,work:work)}
        else{pauseAudio()}
    }
    func previousAudio(){
        guard let work=currentAudioWork,!audioBusy else{return}
        if audioElapsed>3{seekAudio(0)}
        else if audioQueue.indices.contains(audioIndex-1){playAudioIndex(audioIndex-1,work:work)}
    }
    func nowPlaying(){
        guard let track=currentAudio else{return}
        let hidden=localStore?.state.hideMetadata ?? true
        var info:[String:Any]=[MPMediaItemPropertyTitle:hidden ? "音声再生中":track.name,
            MPNowPlayingInfoPropertyElapsedPlaybackTime:audioElapsed,
            MPNowPlayingInfoPropertyPlaybackRate:audioPlaying ? 1.0:0.0]
        if audioDuration>0{info[MPMediaItemPropertyPlaybackDuration]=audioDuration}
        if !hidden{info[MPMediaItemPropertyAlbumTitle]=currentAudioWork?.title ?? "DLsite"}
        MPNowPlayingInfoCenter.default().nowPlayingInfo=info
    }

    // Request an ephemeral signed link, only for the indicated work and one
    // validated browser-optimized audio file (or the JSON catalog).
    // Never expose the response's raw authorization object to Swift or disk.
    nonisolated static let audioGrantScript = #"""
    if(location.origin!=="https://play.dlsite.com") return JSON.stringify({ok:false,stage:"origin",status:401});
    if(typeof workID!=="string" || !/^(RJ|VJ|BJ)[0-9]{6,10}$/.test(workID) ||
       typeof asset!=="string" || (asset && (!/^[A-Za-z0-9_.-]{1,240}$/.test(asset) || asset==="." || asset==="..")) ||
       typeof revision!=="string" || revision.length>128) return JSON.stringify({ok:false,stage:"input"});
    const controller=new AbortController();
    const timer=setTimeout(()=>controller.abort(),15000);
    try {
      const auth=await fetch("/api/v4/download/sign/url?workno="+encodeURIComponent(workID),{
        method:"GET",credentials:"same-origin",redirect:"error",cache:"no-store",
        headers:{"Accept":"application/json","X-Requested-With":"XMLHttpRequest"},signal:controller.signal
      });
      if(!auth.ok) return JSON.stringify({ok:false,stage:"sign",status:auth.status});
      if(!(auth.headers.get("content-type")||"").toLowerCase().includes("json")) return JSON.stringify({ok:false,stage:"sign"});
      const result=await auth.json();
      if(!result || !result.params || typeof result.params!=="object" || Array.isArray(result.params)) return JSON.stringify({ok:false,stage:"sign"});
      const items=Object.entries(result.params);
      if(!items.length || items.length>12 || items.some(([k,v])=>!/^[-A-Za-z0-9_]{1,50}$/.test(k) || k==="v" || (typeof v!=="string" && typeof v!=="number") || String(v).length>12000))
        return JSON.stringify({ok:false,stage:"sign"});
      const number=Number(workID.slice(2));
      if(!Number.isSafeInteger(number)||number<=0)return JSON.stringify({ok:false,stage:"input"});
      const block=String(Math.ceil(number/1000)*1000).padStart(workID.length-2,"0");
      const prefix=workID.slice(0,2);
      const floor={RJ:"doujin",BJ:"books",VJ:"professional"}[prefix];
      const uri=new URL("https://play.dl.dlsite.com/content/work/"+floor+"/"+prefix+block+"/"+workID+"/"+(asset?"optimized/"+encodeURIComponent(asset):"ziptree.json"));
      uri.searchParams.set("v",revision);
      for(const [k,v] of items)uri.searchParams.set(k,String(v));
      return JSON.stringify({ok:true,url:uri.href});
    }catch{return JSON.stringify({ok:false,stage:"network"});}
    finally{clearTimeout(timer);}
    """#

    // Execute only in the already authenticated first-party page. The
    // endpoint allow-list is constant; GETs and a read-only metadata lookup.
    // Strips all account identifiers, auth headers, tokens, and raw responses.
    nonisolated static let purchaseScript = #"""
    if (location.origin !== "https://play.dlsite.com") {
      return JSON.stringify({ok:false,kind:"login",stage:"origin"});
    }
    let stage = "authorize";
    const fail = (kind,status) => {throw {kind, status};};
    const wait = ms => new Promise(resolve => setTimeout(resolve,ms));
    async function request(path,body) {
      const allowed = ["/api/authorize","/api/v4/content/count?last=0",
                       "/api/v4/content/sales?last=0","/api/v4/content/works"];
      if (!allowed.includes(path)) fail("schema");
      const isLookup = path === "/api/v4/content/works";
      if (isLookup !== (body !== undefined)) fail("schema");
      const headers = {"Accept":"application/json","X-Requested-With":"XMLHttpRequest"};
      if (isLookup) {
        headers["Content-Type"] = "application/json";
        const csrf = document.querySelector('meta[name="csrf-token"]')?.getAttribute("content");
        if (csrf) headers["X-CSRF-Token"] = csrf;
      }
      const controller = new AbortController();
      const timer = setTimeout(()=>controller.abort(),15000);
      try {
        const response = await fetch(path,{method:isLookup?"POST":"GET",headers,
          credentials:"same-origin",redirect:"error",cache:"no-store",
          body:isLookup?JSON.stringify(body):undefined,signal:controller.signal});
        if (!response.ok) fail("http",response.status);
        if (!(response.headers.get("content-type")||"").toLowerCase().includes("json")) fail("schema");
        return await response.json();
      } finally { clearTimeout(timer); }
    }
    const workID = value => typeof value==="string" && /^(RJ|BJ|VJ)\d{6,10}$/.test(value);
    const clean = value => typeof value==="string" ? value.trim().slice(0,500) : "";
    function localized(value) {
      if (typeof value==="string") return clean(value);
      if (!value || typeof value!=="object" || Array.isArray(value)) return "";
      return clean(value.ja_JP)||clean(value.ja)||clean(value["ja-jp"])||clean(value.en_US)||
        Object.values(value).map(clean).find(Boolean)||"";
    }
    function artwork(value) {
      if(typeof value!=="string" || value.length>2000) return null;
      try{
        const u=new URL(value,"https://play.dlsite.com/");
        if(u.protocol!=="https:" || u.username || u.password || u.search || u.hash ||
          !(u.hostname==="dlsite.com" || u.hostname.endsWith(".dlsite.com") ||
            u.hostname==="dlsite.jp" || u.hostname.endsWith(".dlsite.jp")))return null;
        return u.href;
      }catch{return null;}
    }
    try {
      const auth = await request("/api/authorize");
      if (!auth || Array.isArray(auth) || !auth.account_id) fail("login");
      // Do not return auth data, including the account identifier.
      stage="count";
      await wait(350);
      const count = await request("/api/v4/content/count?last=0");
      if (!count || !Number.isSafeInteger(count.user) || count.user<0) fail("schema");
      if(count.user===0) return JSON.stringify({ok:true,total:0,items:[],missing:0});
      stage="sales";
      await wait(350);
      const sales = await request("/api/v4/content/sales?last=0");
      if (!Array.isArray(sales) || sales.length===0) fail("schema");
      const ids = new Map();
      for(const sale of sales){
        if(!sale || !workID(sale.workno)) continue;
        const date=clean(sale.sales_date);
        const previous=ids.get(sale.workno);
        if(previous===undefined || date>previous)ids.set(sale.workno,date);
      }
      if(ids.size===0 || ids.size>count.user)fail("schema");
      const wanted=[...ids].sort((a,b)=>(Date.parse(b[1])||0)-(Date.parse(a[1])||0) || a[0].localeCompare(b[0])).slice(0,100);
      const batchSize=Math.max(1,Math.min(50,Number.isSafeInteger(count.page_limit)&&count.page_limit>0?count.page_limit:50));
      const details=new Map();
      stage="details";
      for(let start=0;start<wanted.length;start+=batchSize){
        await wait(450);
        const worknos=wanted.slice(start,start+batchSize).map(x=>x[0]);
        const info=await request("/api/v4/content/works",{worknos});
        if(!info || !Array.isArray(info.works)) fail("schema");
        const set=new Set(worknos);
        for(const work of info.works)
          if(work && set.has(work.workno)) details.set(work.workno,work);
      }
      const items=wanted.map(([id,purchased])=>{
        const work=details.get(id);
        return {id,purchased,title:localized(work?.name)||id,maker:localized(work?.maker?.name),
          type:clean(work?.work_type),cover:artwork(work?.images?.thumb)||artwork(work?.images?.main),
          metadataAvailable:!!work};
      });
      return JSON.stringify({ok:true,total:count.user,items,missing:items.filter(x=>!x.metadataAvailable).length});
    } catch (err) {
      const kind=["login","http","schema"].includes(err?.kind)?err.kind:"network";
      return JSON.stringify({ok:false,stage,kind,status:Number.isInteger(err?.status)?err.status:null});
    }
    """#
}

private struct LOOPDLsiteWebSurface:UIViewRepresentable{
    let web:WKWebView
    func makeUIView(context:Context)->WKWebView {web}
    func updateUIView(_ uiView:WKWebView,context:Context){}
}

@MainActor struct LOOPDLsiteLogin:View {
    @ObservedObject var session:LOOPDLsitePreview
    @Environment(\.dismiss) var dismiss
    var body:some View{
        NavigationStack{
            VStack(spacing:0){
                Label(session.pageHost,systemImage:"lock.shield").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth:.infinity).padding(8)
                if let web=session.web {LOOPDLsiteWebSurface(web:web)}
                else{Spacer();ProgressView();Spacer()}
                VStack(spacing:8){
                    if session.syncing{ProgressView().tint(.white)}
                    Text(session.errorMessage ?? session.message)
                        .foregroundStyle(session.errorMessage == nil ? Color.secondary : Color.orange)
                        .font(.caption).frame(maxWidth:.infinity,alignment:.leading)
                    Button{session.sync{dismiss()}}label:{
                        Label("購入作品の一覧を取得",systemImage:"arrow.triangle.2.circlepath")
                            .frame(maxWidth:.infinity)
                    }.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black).disabled(!session.canSync)
                    Text("この画面では購入一覧のみ取得します。アカウントの操作やパスワード保存は行いません。")
                        .font(.caption2).foregroundStyle(.secondary)
                }.padding(12).background(Color(white:0.12))
            }.background(.black).navigationTitle("DLsite公式ログイン").navigationBarTitleDisplayMode(.inline)
                .toolbar{
                    ToolbarItem(placement:.topBarLeading){Button("閉じる"){dismiss()}.disabled(session.syncing)}
                    ToolbarItem(placement:.topBarTrailing){Button{session.openPlayHome()}label:{Image(systemName:"house")}.disabled(session.syncing).accessibilityLabel("DLsite Playのトップ")}
                }
        }.interactiveDismissDisabled(session.syncing)
    }
}

// Public jacket thumbnails only; cookie-less, ephemeral URLSession,
// no redirect following and no requests outside the DLsite domains.
private final class LOOPDLsiteCoverDelegate:NSObject, URLSessionTaskDelegate, @unchecked Sendable{
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void){completionHandler(nil)}
}
private enum LOOPDLsiteCoverLoader{
    static let session:URLSession={
        let config=URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies=false;config.httpCookieStorage=nil
        config.urlCredentialStorage=nil;config.urlCache=nil
        config.timeoutIntervalForRequest=10;config.timeoutIntervalForResource=15
        return URLSession(configuration:config,delegate:LOOPDLsiteCoverDelegate(),delegateQueue:nil)
    }()
    static func thumbnail(_ url:URL) async -> UIImage?{
        guard LOOPDLsiteHost.cover(url.absoluteString)==url else{return nil}
        do{
            let (bytes,response)=try await session.bytes(from:url)
            guard let response=response as? HTTPURLResponse,(200..<300).contains(response.statusCode),
                  response.mimeType?.hasPrefix("image/")==true,response.expectedContentLength<=5_000_000 else{return nil}
            var data=Data()
            for try await byte in bytes{
                if Task.isCancelled || data.count>=5_000_000{return nil}
                data.append(byte)
            }
            guard let source=CGImageSourceCreateWithData(data as CFData,nil),
                  let image=CGImageSourceCreateThumbnailAtIndex(source,0,[
                    kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceThumbnailMaxPixelSize:360,
                    kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary) else{return nil}
            return UIImage(cgImage:image)
        }catch{return nil}
    }
}
private struct LOOPDLsiteCover:View{
    let rawURL:String?
    @State private var image:UIImage?
    var body:some View{
        // The placeholder determines the square layout. The actual image
        // is an overlay, so its aspect ratio cannot resize the grid cell.
        Color(white:0.15)
            .aspectRatio(1,contentMode:.fit)
            .overlay{
                GeometryReader{g in
                    ZStack{
                        if let image{
                            Image(uiImage:image).resizable().scaledToFill()
                                .frame(width:g.size.width,height:g.size.height)
                                .clipped()
                        }else{
                            Image(systemName:"waveform").font(.system(size:30,weight:.light))
                                .foregroundStyle(.secondary)
                        }
                    }.frame(width:g.size.width,height:g.size.height)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius:12))
            .task(id:rawURL){
                image=nil
                if let url=LOOPDLsiteHost.cover(rawURL){
                    let value=await LOOPDLsiteCoverLoader.thumbnail(url)
                    if !Task.isCancelled{image=value}
                }
            }
    }
}
@MainActor struct LOOPDLsiteLibraryView:View{
    @EnvironmentObject var session:LOOPDLsitePreview
    @State private var showLogin=false
    @State private var confirm=false
    @State private var confirmReset=false
    @State private var search=""
    @State private var audioOnly=false
    private var items:[LOOPDLsiteWork]{
        session.works.filter{ work in
            (!audioOnly || work.type.uppercased()=="SOU") &&
            (search.isEmpty || work.title.localizedCaseInsensitiveContains(search) ||
            work.id.localizedCaseInsensitiveContains(search) || work.maker.localizedCaseInsensitiveContains(search))
        }
    }
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:14){
                HStack{
                    VStack(alignment:.leading,spacing:4){
                        Text("購入済み作品").font(.headline)
                        Text(session.total.map{"取得 \(session.works.count) / 購入 \($0) 件"} ?? "未接続")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button{if session.web==nil{confirm=true}else{showLogin=true}}label:{
                        Label(session.web==nil ? "接続":"再取得",systemImage:session.web==nil ? "person.crop.circle":"arrow.clockwise")
                    }.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black).disabled(session.syncing || session.audioBusy || session.connectionDenied)
                }
                Text("接続試験：最大100件。作品を開くと再生用の音声一覧を取得します。")
                    .font(.caption).foregroundStyle(.secondary)
                if let error=session.errorMessage{
                    Text(error).foregroundStyle(.orange).font(.caption)
                }
                if session.completed{
                    Toggle("音声作品のみ",isOn:$audioOnly).font(.subheadline)
                    if items.isEmpty{ContentUnavailableView("該当する作品がありません",systemImage:"square.stack")}
                    else{
                        LazyVGrid(columns:[GridItem(.flexible(minimum:0),spacing:12),GridItem(.flexible(minimum:0),spacing:12)],spacing:18){
                            ForEach(items){work in
                                NavigationLink{
                                    LOOPDLsiteWorkView(work:work)
                                }label:{
                                    VStack(alignment:.leading,spacing:5){
                                        LOOPDLsiteCover(rawURL:work.cover)
                                        Text(work.title).font(.subheadline.weight(.semibold)).lineLimit(2,reservesSpace:true)
                                            .frame(maxWidth:.infinity,alignment:.leading)
                                        Text(work.maker.isEmpty ? work.id:work.maker).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                            .frame(maxWidth:.infinity,alignment:.leading)
                                    }.frame(maxWidth:.infinity,alignment:.leading).clipped()
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }else{
                    VStack(spacing:12){
                        Image(systemName:"cloud").font(.system(size:44,weight:.light)).foregroundStyle(.secondary)
                        Text("DLsiteの購入ライブラリを確認").font(.headline)
                        Text("本人ログイン後、購入情報をLOOP内に表示します。").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }.frame(maxWidth:.infinity).padding(.vertical,45)
                }
                if session.web != nil{
                    Button("接続を終了・一覧を消去",role:.destructive){confirmReset=true}
                        .font(.caption).disabled(session.syncing || session.audioBusy).padding(.top,12)
                }
            }.padding(16)
        }.clipped().background(.black).searchable(text:$search,prompt:"作品名・サークル・ID")
            .confirmationDialog("DLsite非公式接続を試しますか？",isPresented:$confirm,titleVisibility:.visible){
                Button("リスクを理解して接続"){session.startLogin();showLogin=true}
            }message:{
                Text("DLsiteの公式外部APIではなく、利用許可やアカウントへの影響は未確認です。通常の本人認証を経て、購入情報と再生許可のある音声にアクセスします。認証ブロックは回避しません。パスワード・Cookie・購入一覧や音声はLOOPの保存ファイルや外部サーバーへ書き出しません。")
            }
            .confirmationDialog("この試験接続を終了しますか？",isPresented:$confirmReset){
                Button("終了して一覧を消去",role:.destructive){session.reset()}
            }message:{Text("一時セッションと取得した一覧を消去します。端末内の作品は消えません。")}
            .sheet(isPresented:$showLogin){LOOPDLsiteLogin(session:session)}
    }
}

@MainActor private struct LOOPDLsiteWorkView:View {
    @EnvironmentObject var session:LOOPDLsitePreview
    @EnvironmentObject var streamText:StreamTranscriptManager
    let work:LOOPDLsiteWork
    @State private var choosing=false
    @State private var selection:[LOOPDLsiteTrack]=[]
    private var tracks:[LOOPDLsiteTrack]{session.catalogID==work.id ? session.tracks:[]}
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:18){
                HStack(alignment:.center,spacing:14){
                    LOOPDLsiteCover(rawURL:work.cover).frame(width:116)
                    VStack(alignment:.leading,spacing:6){
                        Text(work.title).font(.headline).fixedSize(horizontal:false,vertical:true)
                        if !work.maker.isEmpty{Text(work.maker).font(.subheadline).foregroundStyle(.secondary)}
                        Text(work.id).font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
                if !tracks.isEmpty{
                    HStack(spacing:10){
                        Button{session.playAudio(tracks,work:work)}label:{
                            Label("すべて再生",systemImage:"play.fill").frame(maxWidth:.infinity)
                        }.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                        Button{selection=[];choosing=true}label:{
                            Label("選んで再生",systemImage:"list.number").frame(maxWidth:.infinity)
                        }.buttonStyle(.bordered).tint(.white)
                    }.font(.subheadline).disabled(!session.canLoadAudio)
                }
                VStack(alignment:.leading,spacing:10){
                    Toggle("自動文字起こし",isOn:Binding(get:{streamText.automatic},set:{streamText.setAutomatic($0)}))
                        .font(.subheadline).disabled(!streamText.available)
                    Toggle("左右を個別に認識",isOn:Binding(get:{streamText.separateChannels},set:{streamText.setSeparateChannels($0)}))
                        .font(.subheadline).disabled(streamText.busy)
                    NavigationLink{StreamTranscriptListView(workID:work.id)}label:{
                        HStack{Label("文字起こし・JSON",systemImage:"text.document");Spacer()
                            Text("\(streamText.selectedRecords.filter{$0.work_id==work.id}.count)件").font(.caption).foregroundStyle(.secondary)
                            Image(systemName:"chevron.right").font(.caption)
                        }.font(.subheadline)
                    }
                    if !streamText.status.isEmpty{Text(streamText.status).font(.caption).foregroundStyle(.secondary)}
                    if !streamText.available{Text(streamText.storageError ?? "iOS 26対応ビルドが必要です。").font(.caption).foregroundStyle(.orange)}
                }.padding(14).background(Color(white:0.10),in:RoundedRectangle(cornerRadius:14))
                HStack{
                    Text("音声").font(.headline)
                    if !tracks.isEmpty{Text("\(tracks.count) トラック").font(.caption).foregroundStyle(.secondary)}
                    Spacer()
                    if session.audioBusy{ProgressView().tint(.white)}
                    Button{session.loadAudio(work)}label:{Image(systemName:"arrow.clockwise").font(.title3)}
                        .disabled(!session.canLoadAudio).accessibilityLabel("音声一覧を取得")
                }
                if let error=session.audioError{Text(error).font(.caption).foregroundStyle(.orange)}
                if tracks.isEmpty{
                    if session.audioBusy{
                        Text("作品の音声一覧を取得中…").foregroundStyle(.secondary)
                    }else{
                        Text(session.catalogID==work.id && session.audioError==nil ? "対応する音声がありません。":"音声ファイル一覧を取得してください。").font(.subheadline).foregroundStyle(.secondary)
                        Button{session.loadAudio(work)}label:{Label("音声一覧を取得",systemImage:"list.bullet").frame(maxWidth:.infinity)}
                            .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black).disabled(!session.canLoadAudio)
                    }
                }else{
                    LazyVStack(spacing:0){
                        ForEach(tracks){track in
                            Button{session.playAudio([track],work:work)}label:{
                                HStack(spacing:12){
                                    Image(systemName:session.currentAudioWork?.id==work.id && session.currentAudio?.id==track.id ? "speaker.wave.2.fill":"waveform")
                                        .foregroundStyle(.secondary).frame(width:24)
                                    VStack(alignment:.leading,spacing:4){
                                        Text(track.name).font(.subheadline).lineLimit(2)
                                        if !track.folder.isEmpty{Text(track.folder).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                                        let target=StreamTranscriptTarget(workID:work.id,workTitle:work.title,path:track.id,name:track.name,revision:session.catalogRevision,asset:track.asset,separateChannels:streamText.separateChannels)
                                        if let record=streamText.records[target.id]{
                                            Text(record.complete ? "文字起こし完了":"部分文字起こしあり").font(.caption2).foregroundStyle(record.complete ? Color.green:Color.secondary)
                                        }else if streamText.activeID==target.id{
                                            Text("文字起こし中").font(.caption2).foregroundStyle(.secondary)
                                        }
                                    }.frame(maxWidth:.infinity,alignment:.leading)
                                    if let seconds=track.seconds{Text(durationText(seconds)).font(.caption).foregroundStyle(.secondary)}
                                }.padding(12).contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(!session.canLoadAudio)
                            Divider().padding(.leading,48)
                        }
                    }.background(Color(white:0.10),in:RoundedRectangle(cornerRadius:14))
                }
                Text("試験版・ネット接続が必要です。文字起こしは再生開始から端末内で実行します。シークや途中終了では部分結果になります。音声自体の保存は行いません。")
                    .foregroundStyle(.secondary).font(.caption)
            }.padding(16)
        }.navigationTitle("作品").navigationBarTitleDisplayMode(.inline)
            .onAppear{if session.catalogID != work.id && session.canLoadAudio {session.loadAudio(work)}}
            .sheet(isPresented:$choosing){
                NavigationStack{
                    List{
                        Section("選択した順番"){
                            if selection.isEmpty{Text("下から音声を選んでください。同じ音声も追加できます。").font(.caption).foregroundStyle(.secondary)}
                            ForEach(Array(selection.enumerated()),id:\.offset){_,track in Text(track.name).font(.subheadline)}
                                .onDelete{selection.remove(atOffsets:$0)}
                                .onMove{selection.move(fromOffsets:$0,toOffset:$1)}
                        }
                        Section("音声を追加"){
                            ForEach(tracks){track in
                                Button{if selection.count<1000{selection.append(track)}}label:{
                                    HStack{Text(track.name).lineLimit(2);Spacer();Image(systemName:"plus.circle")}
                                }.disabled(selection.count>=1000)
                            }
                        }
                    }.navigationTitle("選んで再生").navigationBarTitleDisplayMode(.inline)
                    .toolbar{
                        ToolbarItem(placement:.cancellationAction){Button("閉じる"){choosing=false}}
                        ToolbarItem(placement:.principal){Text("\(selection.count) 件").font(.headline)}
                        ToolbarItem(placement:.confirmationAction){Button("再生"){session.playAudio(selection,work:work);choosing=false}.disabled(selection.isEmpty || !session.canLoadAudio)}
                        ToolbarItem(placement:.bottomBar){EditButton()}
                    }
                }
            }
    }
}

@MainActor struct LOOPDLsiteMiniPlayer:View{
    @EnvironmentObject var session:LOOPDLsitePreview
    @EnvironmentObject var streamText:StreamTranscriptManager
    @State private var expanded=false
    var body:some View{
        if let track=session.currentAudio{
            VStack(alignment:.leading,spacing:8){
                HStack(spacing:12){
                    Button{expanded=true}label:{
                        HStack(spacing:10){
                            Image(systemName:"waveform").font(.title3).frame(width:42,height:42)
                                .background(Color(white:0.19),in:RoundedRectangle(cornerRadius:9))
                            VStack(alignment:.leading,spacing:3){
                                Text(track.name).font(.subheadline.bold()).lineLimit(1)
                                Text(session.audioWaiting ? "接続中…" : "DLsite · "+(session.currentAudioWork?.title ?? "")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength:0)
                        }
                    }.buttonStyle(.plain)
                    if session.audioWaiting{ProgressView().tint(.white)}
                    Button{session.toggleAudio()}label:{Image(systemName:session.audioPlaying || session.audioWaiting ? "pause.fill":"play.fill").font(.title2)}
                        .accessibilityLabel("再生・一時停止")
                    Button{session.nextAudio()}label:{Image(systemName:"forward.end.fill").font(.title3)}.disabled(session.audioBusy)
                        .accessibilityLabel("次の音声")
                    Button{session.stopAudio()}label:{Image(systemName:"xmark").font(.subheadline)}.accessibilityLabel("再生終了")
                }
                if streamText.activeID != nil || streamText.finalizing>0{
                    HStack(spacing:6){Image(systemName:"waveform.badge.mic");Text(streamText.status)}.font(.caption2).foregroundStyle(.secondary)
                }
                if let error=session.audioError{Text(error).font(.caption2).foregroundStyle(.orange)}
            }.padding(12).background(Color(white:0.12),in:RoundedRectangle(cornerRadius:14)).padding(.horizontal,8).padding(.bottom,3)
            .simultaneousGesture(DragGesture(minimumDistance:20).onEnded{v in
                if !session.audioPlaying && !session.audioWaiting && (abs(v.translation.width)>80 || v.translation.height>65){session.stopAudio()}
            })
            .sheet(isPresented:$expanded){
                VStack(spacing:20){
                    Capsule().fill(Color.gray).frame(width:36,height:4).padding(.top,12)
                    Spacer()
                    LOOPDLsiteCover(rawURL:session.currentAudioWork?.cover).frame(maxWidth:280)
                    Text(session.currentAudio?.name ?? "").font(.title2.bold()).multilineTextAlignment(.center).lineLimit(3)
                    Text(session.currentAudioWork?.title ?? "").font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    if session.audioWaiting{ProgressView("接続中")}
                    Slider(value:Binding(get:{min(max(0,session.audioElapsed),max(1,session.audioDuration))},set:{session.seekAudio($0)}),in:0...max(1,session.audioDuration))
                        .disabled(session.audioDuration<=0)
                    HStack{Text(durationText(session.audioElapsed));Spacer();Text(durationText(session.audioDuration))}.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    HStack(spacing:26){
                        Button{session.previousAudio()}label:{Image(systemName:"backward.end.fill").font(.title2)}
                        Button{session.seekAudio(session.audioElapsed-10)}label:{Image(systemName:"gobackward.10").font(.title2)}
                        Button{session.toggleAudio()}label:{Image(systemName:session.audioPlaying || session.audioWaiting ? "pause.circle.fill":"play.circle.fill").font(.system(size:62))}
                        Button{session.seekAudio(session.audioElapsed+10)}label:{Image(systemName:"goforward.10").font(.title2)}
                        Button{session.nextAudio()}label:{Image(systemName:"forward.end.fill").font(.title2)}
                    }
                    if let error=session.audioError{Text(error).font(.caption).foregroundStyle(.orange)}
                    Spacer()
                    Button("閉じる"){expanded=false}.padding(.bottom,14)
                }.padding(.horizontal,24).presentationDragIndicator(.hidden).preferredColorScheme(.dark)
                .onChange(of:session.currentAudio){_,value in if value==nil{expanded=false}}
            }
        }
    }
}


// Stored DLsite results remain accessible without reconnecting the account.
// Keep list, row and transcript detail in separate types so SwiftUI's
// compiler does not have to solve one very deeply nested view expression.
@MainActor struct StreamTranscriptListView: View {
    @EnvironmentObject var text: StreamTranscriptManager
    var workID: String? = nil
    @State private var batch: TranscriptExportBatch?
    @State private var cleanup: URL?
    @State private var error: String?

    private var results: [StreamTranscriptRecord] {
        text.selectedRecords.filter { workID == nil || $0.work_id == workID }
            .sorted { $0.relative_path < $1.relative_path }
    }

    private var separateBinding: Binding<Bool> {
        Binding(get: { text.separateChannels }, set: { text.setSeparateChannels($0) })
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { error != nil }, set: { if !$0 { error = nil } })
    }

    var body: some View {
        List {
            summarySection
            recordsSection
        }
        .navigationTitle("DLsite文字起こし")
        .scrollContentBackground(.hidden)
        .background(.black)
        .sheet(item: $batch, onDismiss: removeExport) { output in
            TranscriptExportPicker(files: output.files) { batch = nil }
        }
        .alert("書き出しに失敗しました", isPresented: errorBinding) {
            Button("OK") { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    private var summarySection: some View {
        let entries = results
        let completeCount = entries.filter { $0.complete }.count
        let partialCount = entries.count - completeCount
        return Section {
            Toggle("左右を個別に認識", isOn: separateBinding)
                .disabled(text.busy)
            LabeledContent("完了", value: String(completeCount) + "件")
            LabeledContent("部分結果", value: String(partialCount) + "件")
            if !text.status.isEmpty {
                Text(text.status).font(.caption).foregroundStyle(.secondary)
            }
            Button(action: exportResults) {
                Label("JSONを一括保存", systemImage: "square.and.arrow.up")
            }
            .disabled(entries.isEmpty)
        } footer: {
            Text("1トラックにつき1つのJSONです。途中終了・シーク・音声の欠落がある場合は部分結果となります。")
        }
    }

    private var recordsSection: some View {
        let entries = results
        return Section("音声") {
            if entries.isEmpty {
                Text("まだ文字起こし結果がありません。自動文字起こしをオンにして音声を再生してください。")
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
            }
            ForEach(entries) { record in
                NavigationLink {
                    StreamTranscriptDetailView(record: record)
                } label: {
                    StreamTranscriptRecordRow(record: record)
                }
            }
        }
    }

    private func exportResults() {
        do {
            let output = try text.export(workID: workID)
            cleanup = output.folder
            batch = output
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func removeExport() {
        if let cleanup { try? FileManager.default.removeItem(at: cleanup) }
        cleanup = nil
    }
}

private struct StreamTranscriptRecordRow: View {
    let record: StreamTranscriptRecord

    private var statusLine: String {
        let status = record.complete ? "完了" : "部分結果"
        let start = durationText(record.recognized_from_seconds)
        let end = durationText(record.recognized_through_seconds)
        let count = String(record.segments.count)
        return "\(status) · \(start)–\(end) · \(count)区間"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(record.file_name).font(.subheadline).lineLimit(2)
            Text(record.work_title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(statusLine)
                .font(.caption2)
                .foregroundStyle(record.complete ? Color.green : Color.secondary)
        }
    }
}

private struct StreamTranscriptDetailView: View {
    let record: StreamTranscriptRecord

    var body: some View {
        List {
            Section {
                Text(record.file_name)
                Text(record.complete ? "完了" : "途中まで").foregroundStyle(.secondary)
            }
            Section("文字起こし") {
                if record.segments.isEmpty {
                    Text("この範囲では認識できる発話がありませんでした。").foregroundStyle(.secondary)
                }
                ForEach(record.segments.indices, id: \.self) { index in
                    StreamTranscriptSegmentRow(segment: record.segments[index])
                }
            }
        }
        .navigationTitle("文字起こし")
    }
}

private struct StreamTranscriptSegmentRow: View {
    let segment: TranscriptSegment

    private var timing: String {
        let start = durationText(segment.start)
        let end = durationText(segment.end)
        return "\(segment.channelLabel) · \(start) – \(end)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(timing)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(segment.text)
        }
    }
}

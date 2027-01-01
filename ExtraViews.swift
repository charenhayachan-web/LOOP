import SwiftUI
import AVKit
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
                NavigationLink{TranscriptListView()}label:{Label("文字起こし・JSON",systemImage:"waveform")}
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
            Section("アプリ情報"){LabeledContent("バージョン",value:"0.5.0 接続試作");LabeledContent("通信",value:"認識モデル取得・DLsite接続時");Text("通常の再生・文字起こしは端末内で処理します。独立保存先を選んだ場合は、再インストール後も同じフォルダの再選択で復元できます。アプリ内保存はアプリを削除すると失われます。").font(.caption).foregroundStyle(.secondary)}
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
    private var generation=UUID()
    private var lastSync:Date?
    private let pauseSeconds:TimeInterval=20
    private(set) var lastReceived:Date?
    var canSync:Bool {ready && !syncing && !connectionDenied}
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
        guard !syncing else{return}
        ready=false;errorMessage=nil
        web?.load(URLRequest(url:LOOPDLsiteHost.play,cachePolicy:.reloadIgnoringLocalCacheData))
    }
    func reset(){
        generation=UUID()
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
        if syncing,navigationAction.targetFrame?.isMainFrame != false {decisionHandler(.cancel);return}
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
        if !syncing,LOOPDLsiteHost.loginNavigation(navigationAction.request.url){webView.load(navigationAction.request)}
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
                    Text("音声は取得しません。アカウントの操作やパスワード保存は行いません。")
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
                    kCGImageSourceCreateThumbnailMaxPixelSize:360,
                    kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary) else{return nil}
            return UIImage(cgImage:image)
        }catch{return nil}
    }
}
private struct LOOPDLsiteCover:View{
    let rawURL:String?
    @State private var image:UIImage?
    var body:some View{
        ZStack{
            Color(white:0.15)
            if let image{Image(uiImage:image).resizable().scaledToFill()}
            else{Image(systemName:"waveform").font(.system(size:30,weight:.light)).foregroundStyle(.secondary)}
        }.aspectRatio(1,contentMode:.fit).clipped().clipShape(RoundedRectangle(cornerRadius:12))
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
                    }.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black).disabled(session.syncing || session.connectionDenied)
                }
                Text("接続試験：購入一覧のみ。最大100件を表示。音声再生・文字起こしは未対応。")
                    .font(.caption).foregroundStyle(.secondary)
                if let error=session.errorMessage{
                    Text(error).foregroundStyle(.orange).font(.caption)
                }
                if session.completed{
                    Toggle("音声作品のみ",isOn:$audioOnly).font(.subheadline)
                    if items.isEmpty{ContentUnavailableView("該当する作品がありません",systemImage:"square.stack")}
                    else{
                        LazyVGrid(columns:[GridItem(.flexible(),spacing:12),GridItem(.flexible(),spacing:12)],spacing:18){
                            ForEach(items){work in
                                NavigationLink{
                                    ScrollView{
                                        VStack(alignment:.leading,spacing:14){
                                            LOOPDLsiteCover(rawURL:work.cover).frame(maxWidth:260).frame(maxWidth:.infinity)
                                            Text(work.title).font(.title2.bold())
                                            if !work.maker.isEmpty{Text(work.maker).foregroundStyle(.secondary)}
                                            LabeledContent("作品ID",value:work.id)
                                            if !work.purchased.isEmpty{LabeledContent("購入日",value:work.purchased)}
                                            if !work.type.isEmpty{LabeledContent("作品タイプ",value:work.type)}
                                            Text("この版では購入確認と作品情報表示までです。再生する音声ファイルは取得していません。")
                                                .foregroundStyle(.secondary).font(.subheadline)
                                        }.padding(20)
                                    }.navigationTitle("作品情報").navigationBarTitleDisplayMode(.inline)
                                }label:{
                                    VStack(alignment:.leading,spacing:5){
                                        LOOPDLsiteCover(rawURL:work.cover)
                                        Text(work.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                                        Text(work.maker.isEmpty ? work.id:work.maker).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }.frame(maxWidth:.infinity,alignment:.leading)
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
                        .font(.caption).disabled(session.syncing).padding(.top,12)
                }
            }.padding(16)
        }.background(.black).searchable(text:$search,prompt:"作品名・サークル・ID")
            .confirmationDialog("DLsite非公式接続を試しますか？",isPresented:$confirm,titleVisibility:.visible){
                Button("リスクを理解して接続"){session.startLogin();showLogin=true}
            }message:{
                Text("DLsiteの公式外部APIではなく、利用許可やアカウントへの影響は未確認です。通常の本人認証を経て、購入情報だけを読み取ります。認証ブロックは回避しません。パスワード・Cookie・購入一覧はLOOPの保存ファイルや外部サーバーへ書き出しません。")
            }
            .confirmationDialog("この試験接続を終了しますか？",isPresented:$confirmReset){
                Button("終了して一覧を消去",role:.destructive){session.reset()}
            }message:{Text("一時セッションと取得した一覧を消去します。端末内の作品は消えません。")}
            .sheet(isPresented:$showLogin){LOOPDLsiteLogin(session:session)}
    }
}

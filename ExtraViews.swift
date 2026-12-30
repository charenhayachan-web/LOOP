import SwiftUI
import AVKit
import QuickLook
import WebKit
import UIKit
import ImageIO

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
    var body:some View{
        List{
            Section("プライバシー"){
                Toggle("ロック画面の作品情報を隠す",isOn:$s.state.hideMetadata).onChange(of:s.state.hideMetadata){_,_ in s.nowPlaying();s.save()}
                Text("オンの場合は「音声再生中」と表示し、ジャケットを表示しません。").font(.caption).foregroundStyle(.secondary)
            }
            Section("ストレージ"){
                LabeledContent("ライブラリ",value:byteText(s.totalBytes))
                LabeledContent("端末の空き容量（目安）",value:byteText(Importer.freeBytes(s.root)))
                ForEach(s.state.works.sorted{s.bytes($0.id)>s.bytes($1.id)}){w in LabeledContent(w.title,value:byteText(s.bytes(w.id)))}
            }
            Section("取り込み"){
                LabeledContent("ZIP・RAR・7z",value:"自動解凍")
                LabeledContent("元の圧縮ファイル",value:"成功後に削除")
                Text("ファイル提供元が削除を許可しない場合は元ファイルが残ります。暗号化・分割圧縮は非対応。").font(.caption).foregroundStyle(.secondary)
            }
            Section("アプリ情報"){LabeledContent("バージョン",value:"0.1.0");LabeledContent("通信",value:"なし");Text("ファイルは端末内に保存します。アプリを削除すると保存データも失われます。").font(.caption).foregroundStyle(.secondary)}
        }.scrollContentBackground(.hidden).background(.black).navigationTitle("設定")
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

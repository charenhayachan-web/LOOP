import SwiftUI
import UIKit
import ImageIO
import UniformTypeIdentifiers

@main @MainActor struct LOOPApp: App {
    @StateObject private var store=LoopStore()
    @Environment(\.scenePhase) private var phase
    var body:some Scene{
        WindowGroup {
            RootView().environmentObject(store).preferredColorScheme(.dark)
                .onOpenURL{store.startImport([$0])}
                .onChange(of:phase){_,value in if value != .active{store.save()}}
        }
    }
}
struct RootView:View {
    @EnvironmentObject var store:LoopStore
    @State private var tab=0
    @State private var showPlayer=false
    var body:some View{
        VStack(spacing:0){
            Group{
                switch tab {
                case 0: NavigationStack{LibraryView()}
                case 1: NavigationStack{PlaylistsView()}
                case 2: NavigationStack{HistoryView()}
                default: NavigationStack{SettingsView()}
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            if store.importing {
                VStack(alignment:.leading,spacing:6){
                    HStack{Text(store.importMessage).font(.caption);Spacer();Button("中止"){store.cancelImport()}.font(.caption)}
                    ProgressView(value:store.importProgress).tint(.white)
                }.padding(12).background(Color(white:0.12))
            }
            if let f=store.current {
                HStack(spacing:12){
                    Button{showPlayer=true}label:{HStack(spacing:10){
                        CoverView(url:store.cover(for:f),size:42)
                        VStack(alignment:.leading,spacing:3){Text(f.name).font(.subheadline.bold()).lineLimit(1);Text(store.work(f.workID)?.title ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                        Spacer(minLength:0)
                    }}.buttonStyle(.plain)
                    Button{store.toggle()}label:{Image(systemName:store.playing ? "pause.fill":"play.fill").font(.title2)}.accessibilityLabel("再生・停止")
                    Button{store.next()}label:{Image(systemName:"forward.end.fill").font(.title3)}.accessibilityLabel("次の音声")
                }.padding(12).background(Color(white:0.12)).clipShape(RoundedRectangle(cornerRadius:14)).padding(.horizontal,8).padding(.bottom,3)
            }
            HStack{
                tabButton(0,"square.stack","ライブラリ")
                tabButton(1,"music.note.list","プレイリスト")
                tabButton(2,"clock","履歴")
                tabButton(3,"gearshape","設定")
            }.padding(.top,9).padding(.bottom,4).background(Color.black)
        }.background(Color.black).tint(.white)
        .sheet(isPresented:$showPlayer){PlayerView().environmentObject(store)}
        .alert("LOOP",isPresented:Binding(get:{store.alert != nil},set:{if !$0{store.alert=nil}})){Button("OK"){store.alert=nil}}message:{Text(store.alert ?? "")}
    }
    func tabButton(_ i:Int,_ icon:String,_ title:String)->some View{
        Button{tab=i}label:{
            VStack(spacing:5){Image(systemName:icon).font(.system(size:21));Text(title).font(.system(size:10))}
                .foregroundStyle(tab==i ? Color.white:Color.gray).frame(maxWidth:.infinity)
        }.buttonStyle(.plain)
    }
}
struct CoverView:View {
    let url:URL?
    let size:CGFloat
    var body:some View{
        ZStack{RoundedRectangle(cornerRadius:10).fill(Color(white:0.16))
            if let url=url,let ui=coverThumbnail(url,maxPixels:Int(max(120,min(size*2,1024)))){Image(uiImage:ui).resizable().scaledToFill()}
            else{Image(systemName:"waveform").font(.system(size:size*0.32,weight:.light)).foregroundStyle(.gray)}
        }.frame(width:size,height:size).clipped().clipShape(RoundedRectangle(cornerRadius:10))
    }
}
struct DocumentPicker:UIViewControllerRepresentable {
    let folders:Bool
    let completion:([URL])->Void
    func makeCoordinator()->Coordinator{Coordinator(completion)}
    func makeUIViewController(context:Context)->UIDocumentPickerViewController{
        let types:[UTType]=folders ? [.folder]:[.item]
        let p=UIDocumentPickerViewController(forOpeningContentTypes:types,asCopy:false)
        p.allowsMultipleSelection=true;p.delegate=context.coordinator;return p
    }
    func updateUIViewController(_ c:UIDocumentPickerViewController,context:Context){}
    class Coordinator:NSObject,UIDocumentPickerDelegate{
        let completion:([URL])->Void
        init(_ cb:@escaping([URL])->Void){completion=cb}
        func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]){completion(urls)}
        func documentPickerWasCancelled(_ controller:UIDocumentPickerViewController){completion([])}
    }
}

func coverThumbnail(_ url:URL,maxPixels:Int)->UIImage?{
    guard let src=CGImageSourceCreateWithURL(url as CFURL,nil),
          let cg=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:maxPixels,kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary)
    else{return nil}
    return UIImage(cgImage:cg)
}

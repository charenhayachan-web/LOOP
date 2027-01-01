import SwiftUI
import UIKit

enum SortChoice:String,CaseIterable {case name="名前",added="追加日",count="再生回数",size="容量"}
enum FilterChoice:String,CaseIterable {case all="すべて",favorite="お気に入り",unplayed="未再生"}
@MainActor struct LibraryView:View {
    @EnvironmentObject var s:LoopStore
    @State private var dlsiteMode=false
    @State private var search=""
    @State private var sort=SortChoice.added
    @State private var filter=FilterChoice.all
    @State private var importing=false
    @State private var folders=false
    @State private var newWork=false
    @State private var name=""
    @State private var showSelection=false
    @State private var selected:[UUID]=[]
    @State private var selectMode=false
    var works:[Work]{
        var a=s.state.works.filter{w in
            let files=s.state.files.filter{$0.workID==w.id}
            let searchOK=search.isEmpty || w.title.localizedCaseInsensitiveContains(search) || w.tags.joined(separator:" ").localizedCaseInsensitiveContains(search) || files.contains{$0.path.localizedCaseInsensitiveContains(search) || $0.tags.joined(separator:" ").localizedCaseInsensitiveContains(search)}
            let filterOK=filter == .all || (filter == .favorite && (w.favorite || files.contains{$0.favorite})) || (filter == .unplayed && files.filter{$0.kind == .audio}.allSatisfy{$0.playCount==0})
            return searchOK && filterOK
        }
        a.sort{a,b in
            switch sort {
            case .name:return natural(a.title,b.title)
            case .added:return a.created>b.created
            case .size:return s.bytes(a.id)>s.bytes(b.id)
            case .count:return s.state.files.filter{$0.workID==a.id}.reduce(0){$0+$1.playCount}>s.state.files.filter{$0.workID==b.id}.reduce(0){$0+$1.playCount}
            }
        }
        return a
    }
    var body:some View{
        VStack(spacing:0){
            Picker("ライブラリ",selection:$dlsiteMode){
                Text("端末内").tag(false)
                Text("DLsite").tag(true)
            }.pickerStyle(.segmented).padding(.horizontal,16).padding(.top,6).padding(.bottom,4).background(Color.black)
            if dlsiteMode {LOOPDLsiteLibraryView()}
            else{localContent}
        }.background(.black).navigationTitle("ライブラリ")
    }
    private var localContent:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                Picker("表示",selection:$s.state.folderMode){Text("作品").tag(false);Text("フォルダ").tag(true)}.pickerStyle(.segmented).onChange(of:s.state.folderMode){_,_ in s.save()}
                HStack{
                    Menu{Picker("絞り込み",selection:$filter){ForEach(FilterChoice.allCases,id:\.self){Text($0.rawValue).tag($0)}}}label:{Label(filter.rawValue,systemImage:"line.3.horizontal.decrease.circle")}
                    Spacer()
                    Menu{Picker("並べ替え",selection:$sort){ForEach(SortChoice.allCases,id:\.self){Text($0.rawValue).tag($0)}}}label:{Label(sort.rawValue,systemImage:"arrow.up.arrow.down")}
                }.font(.subheadline).foregroundStyle(.secondary)
                if works.isEmpty {
                    VStack(spacing:14){Image(systemName:"square.stack").font(.system(size:52,weight:.ultraLight)).foregroundStyle(.secondary)
                        Text(search.isEmpty ? "ライブラリは空です":"該当する作品なし").font(.headline)
                        if search.isEmpty{Text("ファイルまたは圧縮ファイルを取り込む").font(.subheadline).foregroundStyle(.secondary);Button{folders=false;importing=true}label:{Label("取り込む",systemImage:"plus").padding(.horizontal,22).padding(.vertical,12).background(.white).foregroundStyle(.black).clipShape(Capsule())}}
                    }.frame(maxWidth:.infinity).padding(.vertical,55)
                } else if s.state.folderMode{
                    ForEach(works){w in NavigationLink{WorkView(workID:w.id,folderMode:true)}label:{
                        HStack(spacing:12){Image(systemName:"folder.fill").font(.title).foregroundStyle(.gray);VStack(alignment:.leading){Text(w.title).lineLimit(2);Text(byteText(s.bytes(w.id))).font(.caption).foregroundStyle(.secondary)};Spacer();Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)}
                    }.buttonStyle(.plain).padding(.vertical,7)}
                }else{
                    LazyVGrid(columns:[GridItem(.flexible(),spacing:12),GridItem(.flexible(),spacing:12)],spacing:18){
                        ForEach(works){w in NavigationLink{WorkView(workID:w.id,folderMode:false)}label:{
                            VStack(alignment:.leading,spacing:7){
                                GeometryReader{g in CoverView(url:s.cover(w),size:g.size.width)}.aspectRatio(1,contentMode:.fit)
                                Text(w.title).font(.subheadline.weight(.semibold)).lineLimit(2).frame(maxWidth:.infinity,alignment:.leading)
                                Text("\(s.state.files.filter{$0.workID==w.id && $0.kind == .audio}.count) トラック").font(.caption).foregroundStyle(.secondary)
                            }
                        }.buttonStyle(.plain)}
                    }
                }
                if !search.isEmpty {
                    Text("一致する音声").font(.headline)
                    ForEach(s.state.files.filter{$0.kind == .audio && ($0.path.localizedCaseInsensitiveContains(search) || $0.tags.joined(separator:" ").localizedCaseInsensitiveContains(search))}){f in
                        Button{s.play([f.id])}label:{FileRow(file:f,subtitle:s.work(f.workID)?.title ?? "")}.buttonStyle(.plain)
                    }
                }
            }.padding(16).padding(.bottom,86)
        }.overlay(alignment:.bottomTrailing){
            Menu{
                Button{folders=false;importing=true}label:{Label("ファイル・圧縮ファイル",systemImage:"doc.badge.plus")}
                Button{folders=true;importing=true}label:{Label("フォルダを取り込む",systemImage:"folder.badge.plus")}
                Button{name="";newWork=true}label:{Label("空の作品フォルダを作成",systemImage:"folder.badge.plus")}
            }label:{
                Image(systemName:"plus").font(.system(size:26,weight:.medium))
                    .foregroundStyle(.black).frame(width:58,height:58)
                    .background(.white,in:Circle()).shadow(color:.black.opacity(0.35),radius:10,y:3)
            }.accessibilityLabel("取り込む").padding(.trailing,18).padding(.bottom,14)
        }.navigationTitle("ライブラリ").searchable(text:$search,prompt:"作品、ファイル、タグ")
        .toolbar{
            ToolbarItem(placement:.topBarLeading){Button{showSelection=true}label:{Image(systemName:"checklist").accessibilityLabel("音声を複数選択")}}
            ToolbarItem(placement:.topBarTrailing){
                if s.miniPlayerHidden && s.current != nil {Button{s.revealMiniPlayer()}label:{Image(systemName:"play.circle").font(.title2).accessibilityLabel("ミニプレイヤーを表示")}}
            }
        }
        .sheet(isPresented:$importing){DocumentPicker(folders:folders){urls in importing=false;s.startImport(urls)}}
        .sheet(isPresented:$showSelection){SelectTracksView(initial:[])}
        .alert("新規フォルダ",isPresented:$newWork){TextField("名前",text:$name);Button("作成"){s.createWork(name)};Button("キャンセル",role:.cancel){}}
    }
}
struct FileRow:View {
    var file:MediaFile
    var subtitle:String=""
    var body:some View{
        HStack(spacing:12){
            Image(systemName:icon).font(.system(size:19)).foregroundStyle(.secondary).frame(width:27)
            VStack(alignment:.leading,spacing:4){Text(file.name).font(.subheadline).lineLimit(2)
                Text(subtitle.isEmpty ? (file.duration>0 ? durationText(file.duration)+" · "+byteText(file.bytes):byteText(file.bytes)):subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            };Spacer(minLength:0)
            if file.favorite{Image(systemName:"heart.fill").foregroundStyle(.white).font(.caption)}
        }.contentShape(Rectangle())
    }
    var icon:String{switch file.kind{case .audio:return "waveform";case .image:return "photo";case .video:return "film";default:return "doc"}}
}
struct WorkView:View {
    @EnvironmentObject var s:LoopStore
    @EnvironmentObject var t:LoopTranscriptionManager
    let workID:UUID
    var folderMode:Bool
    var folder:String=""
    @State private var selectMode=false
    @State private var selection:[UUID]=[]
    @State private var manageMode=false
    @State private var managed=Set<UUID>()
    @State private var selectionSheet=false
    @State private var transcriptSheet=false
    @State private var preview:MediaFile?
    @State private var input=""
    @State private var prompt:String?
    @State private var fileTarget:UUID?
    @State private var folderTarget:String?
    @State private var moveSheet=false
    @State private var confirmDelete=false
    @State private var sort=SortChoice.name
    @State private var filter=FilterChoice.all
    @Environment(\.dismiss) private var dismiss
    var work:Work?{s.work(workID)}
    var allFiles:[MediaFile]{
        var files=s.state.files.filter{$0.workID==workID && (!folderMode || $0.parent==folder)}
        files=files.filter{filter == .all || (filter == .favorite && $0.favorite) || (filter == .unplayed && $0.kind == .audio && $0.playCount==0)}
        switch sort{case .name:files.sort{natural($0.path,$1.path)};case .added:files.reverse();case .count:files.sort{$0.playCount>$1.playCount};case .size:files.sort{$0.bytes>$1.bytes}}
        return files
    }
    var audio:[MediaFile]{allFiles.filter{$0.kind == .audio}}
    var folders:[String]{(work?.folders ?? []).filter{($0 as NSString).deletingLastPathComponent==folder}.sorted(by:natural)}
    var body:some View{
        List{
            if folder.isEmpty,let w=work {
                Section{
                    HStack(spacing:15){CoverView(url:s.cover(w),size:100)
                        VStack(alignment:.leading,spacing:5){Text(w.title).font(.title3.bold());Text(byteText(s.bytes(w.id))).font(.caption).foregroundStyle(.secondary);if !w.tags.isEmpty{Text(w.tags.joined(separator:"  ·  ")).font(.caption).foregroundStyle(.secondary)}}
                    }
                    HStack(spacing:8){
                        Button{let ids=s.state.files.filter{$0.workID==workID && $0.kind == .audio}.sorted{natural($0.path,$1.path)}.map(\.id);s.play(ids)}label:{Label("全て再生",systemImage:"play.fill").lineLimit(1).minimumScaleFactor(0.72).frame(maxWidth:.infinity)}
                            .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                            .disabled(s.state.files.filter{$0.workID==workID && $0.kind == .audio}.isEmpty)
                        Button{selection=[];selectMode=false;manageMode=false;selectionSheet=true}label:{Label("選んで再生",systemImage:"checklist").lineLimit(1).minimumScaleFactor(0.72).frame(maxWidth:.infinity)}
                            .buttonStyle(.bordered).tint(.white)
                            .disabled(s.state.files.filter{$0.workID==workID && $0.kind == .audio}.isEmpty)
                        Button{s.toggleFavoriteWork(workID)}label:{Image(systemName:w.favorite ? "heart.fill":"heart").font(.title3).frame(width:32,height:36)}
                            .buttonStyle(.borderless).accessibilityLabel("お気に入り")
                    }.font(.subheadline.weight(.medium))
                }.listRowBackground(Color(white:0.08))
            }
            if folderMode && !folders.isEmpty {
                Section("フォルダ"){
                    ForEach(folders,id:\.self){p in
                        NavigationLink{WorkView(workID:workID,folderMode:true,folder:p)}label:{Label((p as NSString).lastPathComponent,systemImage:"folder")}
                            .contextMenu{
                                Button("名前変更"){folderTarget=p;ask("フォルダ名",(p as NSString).lastPathComponent)}
                                Button("移動"){folderTarget=p;fileTarget=nil;managed=[];moveSheet=true}
                                Button("フォルダを削除",role:.destructive){folderTarget=p;fileTarget=nil;managed=[];confirmDelete=true}
                            }
                    }
                }
            }
            Section{
                ForEach(audio){f in row(f)}
                if audio.isEmpty{Text("音声なし").foregroundStyle(.secondary)}
            }header:{
                HStack{Text("音声");Spacer();Menu{Picker("並べ替え",selection:$sort){ForEach(SortChoice.allCases,id:\.self){Text($0.rawValue).tag($0)}};Picker("絞り込み",selection:$filter){ForEach(FilterChoice.allCases,id:\.self){Text($0.rawValue).tag($0)}}}label:{Image(systemName:"line.3.horizontal.decrease.circle")}}
            }
            if !allFiles.filter({$0.kind != .audio}).isEmpty{
                Section("関連ファイル"){ForEach(allFiles.filter{$0.kind != .audio}){row($0)}}
            }
        }.listStyle(.insetGrouped).scrollContentBackground(.hidden).background(Color.black)
        .navigationTitle(folder.isEmpty ? (work?.title ?? "作品"):(folder as NSString).lastPathComponent).navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge:.bottom){
            if selectMode{
                HStack{Button("解除"){selection=[]};Spacer();Text("\(selection.count) 件").font(.subheadline);Spacer();Button("選択を確認"){selectionSheet=true}.disabled(selection.isEmpty)}.padding().background(.ultraThinMaterial)
            }else if manageMode{
                HStack{Button("全選択"){managed=Set(allFiles.map(\.id))};Spacer();Button("移動"){folderTarget=nil;fileTarget=nil;moveSheet=true}.disabled(managed.isEmpty);Button("削除",role:.destructive){folderTarget=nil;fileTarget=nil;confirmDelete=true}.disabled(managed.isEmpty)}.padding().background(.ultraThinMaterial)
            }
        }
        .toolbar{
            ToolbarItem(placement:.topBarTrailing){Menu{
                Button(selectMode ? "選択モードを終了":"再生順を選択"){selectMode.toggle();manageMode=false;selection=[]}
                Button(manageMode ? "管理モードを終了":"複数ファイルを管理"){manageMode.toggle();selectMode=false;managed=[]}
                Button("音声をまとめて選択"){selection=audio.map(\.id);selectionSheet=true}
                Button("文字起こし・JSON"){transcriptSheet=true}
                Button("新規フォルダ"){ask("新規フォルダ","")}
                if folder.isEmpty{Button("作品名変更"){ask("作品名",work?.title ?? "")};Button("タグを編集"){ask("作品タグ",work?.tags.joined(separator:",") ?? "")};Button("作品を削除",role:.destructive){fileTarget=nil;folderTarget=nil;managed=[];confirmDelete=true}}
            }label:{Image(systemName:"ellipsis.circle").font(.title3)}}
        }
        .sheet(isPresented:$selectionSheet){SelectTracksView(initial:selection,scopeWorkID:workID).onDisappear{selection=[];selectMode=false}}
        .sheet(isPresented:$transcriptSheet){
            NavigationStack{TranscriptListView(workID:workID).toolbar{Button("閉じる"){transcriptSheet=false}}}
        }
        .sheet(item:$preview){f in PreviewView(file:f)}
        .sheet(isPresented:$moveSheet){MoveDestinationView{wid,p in
            if let path=folderTarget{s.moveFolder(workID,path,to:wid,parent:p)}
            else{for id in (fileTarget.map{[$0]} ?? Array(managed)){s.moveFile(id,to:wid,folder:p)}}
            fileTarget=nil;folderTarget=nil;managed=[];manageMode=false
        }}
        .alert(prompt ?? "",isPresented:Binding(get:{prompt != nil},set:{if !$0{prompt=nil}})){
            TextField("入力",text:$input);Button("保存"){let action=prompt ?? "";perform(action);prompt=nil};Button("キャンセル",role:.cancel){prompt=nil}
        }
        .confirmationDialog("削除しますか？ この操作は元に戻せません",isPresented:$confirmDelete,titleVisibility:.visible){
            Button("削除",role:.destructive){
                if let p=folderTarget{s.deleteFolder(workID,p)}else if let id=fileTarget{s.deleteFiles([id])}else if !managed.isEmpty{s.deleteFiles(Array(managed));managed=[];manageMode=false}else{s.deleteWork(workID);dismiss()}
                folderTarget=nil;fileTarget=nil
            }
        }
    }
    func ask(_ title:String,_ value:String){input=value;prompt=title}
    func perform(_ action:String){
        switch action{
        case "作品名":s.renameWork(workID,input)
        case "作品タグ":s.setWorkTags(workID,input)
        case "新規フォルダ":s.makeFolder(workID,folder,input)
        case "ファイル名":if let id=fileTarget,let f=s.file(id){s.moveFile(id,to:f.workID,folder:f.parent,newName:input)}
        case "ファイルタグ":if let id=fileTarget{s.setTags(id,input)}
        case "フォルダ名":if let p=folderTarget{s.moveFolder(workID,p,to:workID,parent:(p as NSString).deletingLastPathComponent,newName:input)}
        default:break
        };fileTarget=nil;folderTarget=nil
    }
    func row(_ f:MediaFile)->some View{
        HStack{
            Button{
                if manageMode{if managed.contains(f.id){managed.remove(f.id)}else{managed.insert(f.id)}}
                else if selectMode && f.kind == .audio{selection.append(f.id)}
                else if f.kind == .audio{s.play([f.id])}
                else{preview=f}
            }label:{
                HStack{
                    if manageMode{Image(systemName:managed.contains(f.id) ? "checkmark.circle.fill":"circle")}
                    FileRow(file:f,subtitle:folderMode ? "":f.parent)
                    if selectMode && f.kind == .audio{let n=selection.enumerated().filter{$0.element==f.id}.map{String($0.offset+1)};Text(n.isEmpty ? "+":n.joined(separator:",")).font(.caption).lineLimit(2).foregroundStyle(.secondary)}
                }
            }.buttonStyle(.plain)
            if selectMode && selection.contains(f.id){Button{if let i=selection.lastIndex(of:f.id){selection.remove(at:i)}}label:{Image(systemName:"minus.circle")}.buttonStyle(.borderless)}
        }.contextMenu{
            if f.kind == .audio{
                Button("次に再生"){s.add([f.id],next:true)}
                Button("再生キューに追加"){s.add([f.id])}
                Button("文字起こし"){t.enqueue([f.id]);transcriptSheet=true}.disabled(!t.available || t.completed.contains(f.id))
                Menu("プレイリストに追加"){ForEach(s.state.playlists){p in Button(p.title){s.appendPlaylist(p.id,[f.id])}}}
            }
            Button(f.favorite ? "お気に入り解除":"お気に入り"){s.toggleFavorite(f.id)}
            if f.kind == .image{Button("ジャケットに設定"){s.setCover(workID,f.id)}}
            Button("名前変更"){fileTarget=f.id;ask("ファイル名",f.name)}
            Button("タグ編集"){fileTarget=f.id;ask("ファイルタグ",f.tags.joined(separator:","))}
            Button("移動"){fileTarget=f.id;folderTarget=nil;managed=[];moveSheet=true}
            Button("削除",role:.destructive){fileTarget=f.id;folderTarget=nil;managed=[];confirmDelete=true}
        }
    }
}
struct MoveDestinationView:View {
    @EnvironmentObject var s:LoopStore
    @Environment(\.dismiss) private var dismiss
    let done:(UUID,String)->Void
    var body:some View{NavigationStack{List{ForEach(s.state.works){w in Section(w.title){Button("作品の最上位"){done(w.id,"");dismiss()};ForEach(w.folders.sorted(by:natural),id:\.self){p in Button(p){done(w.id,p);dismiss()}}}}}.navigationTitle("移動先").toolbar{Button("閉じる"){dismiss()}}}}
}

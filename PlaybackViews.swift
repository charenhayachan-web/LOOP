import SwiftUI
import AVKit
import QuickLook
import UIKit

struct SelectTracksView:View {
    @EnvironmentObject var s:LoopStore
    @Environment(\.dismiss) private var dismiss
    var initial:[UUID]
    var scopeWorkID:UUID?
    @State private var selected:[UUID]
    @State private var search=""
    @State private var name=""
    @State private var create=false
    @State private var showOrder=false
    init(initial:[UUID],scopeWorkID:UUID?=nil){
        self.initial=initial;self.scopeWorkID=scopeWorkID
        _selected=State(initialValue:initial)
    }
    var matches:[MediaFile]{s.state.files.filter{f in f.kind == .audio && (scopeWorkID == nil || f.workID == scopeWorkID) && (search.isEmpty || f.path.localizedCaseInsensitiveContains(search) || (s.work(f.workID)?.title.localizedCaseInsensitiveContains(search) ?? false))}.sorted{natural((s.work($0.workID)?.title ?? "")+"/"+$0.path,(s.work($1.workID)?.title ?? "")+"/"+$1.path)}}
    var body:some View{
        NavigationStack{
            List{
                Section{
                    ForEach(matches){f in HStack{
                        Button{selected.append(f.id)}label:{
                            HStack{FileRow(file:f,subtitle:s.work(f.workID)?.title ?? "")
                                let positions=selected.enumerated().filter{$0.element==f.id}.map{String($0.offset+1)}
                                Text(positions.isEmpty ? "+":positions.joined(separator:", ")).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(3)
                            }
                        }.buttonStyle(.plain)
                        if selected.contains(f.id){Button{if let i=selected.lastIndex(of:f.id){selected.remove(at:i)}}label:{Image(systemName:"minus.circle")}.buttonStyle(.borderless)}
                    }}
                }header:{Text("タップした順に追加・同じ音声も選択可能")}
            }.scrollContentBackground(.hidden).background(.black).searchable(text:$search,prompt:"音声を検索")
            .navigationTitle("再生順を選択").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.topBarLeading){Button("閉じる"){dismiss()}};ToolbarItem(placement:.topBarTrailing){Button("解除"){selected=[]}}}
            .safeAreaInset(edge:.bottom){
                VStack(spacing:10){
                    HStack{Text("\(selected.count) 件").font(.subheadline.weight(.medium));Spacer();Button("再生順を見る"){showOrder=true}.disabled(selected.isEmpty)}
                    HStack{
                        Button{s.play(selected,ordered:true);dismiss()}label:{Label("再生",systemImage:"play.fill").frame(maxWidth:.infinity)}.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                        Menu{Button("次に再生"){s.add(selected,next:true);dismiss()};Button("最後に追加"){s.add(selected);dismiss()};Button("新規プレイリスト"){name="";create=true};Menu("既存のプレイリスト"){ForEach(s.state.playlists){p in Button(p.title){s.appendPlaylist(p.id,selected);dismiss()}}}}label:{Label("追加・保存",systemImage:"plus").frame(maxWidth:.infinity)}.buttonStyle(.bordered)
                    }.disabled(selected.isEmpty)
                }.padding().background(.ultraThinMaterial)
            }
            .sheet(isPresented:$showOrder){NavigationStack{List{ForEach(Array(selected.enumerated()),id:\.offset){i,id in HStack{Text("\(i+1)").foregroundStyle(.secondary);Text(s.file(id)?.name ?? "削除済み");Spacer()}}.onMove{selected.move(fromOffsets:$0,toOffset:$1)}.onDelete{selected.remove(atOffsets:$0)}}.environment(\.editMode,.constant(.active)).navigationTitle("選択順").toolbar{Button("完了"){showOrder=false}}}}
            .alert("プレイリスト名",isPresented:$create){TextField("名前",text:$name);Button("保存"){s.addPlaylist(name,selected);dismiss()};Button("キャンセル",role:.cancel){}}
        }
    }
}
struct PlayerView:View {
    @EnvironmentObject var s:LoopStore
    @Environment(\.dismiss) private var dismiss
    @State private var queue=false
    @State private var select=false
    @State private var name=""
    @State private var savePlaylist=false
    @State private var dragging:Double?=nil
    var body:some View{
        GeometryReader{g in
            ScrollView{
                VStack(alignment:.leading,spacing:20){
                    HStack{Button{dismiss()}label:{Image(systemName:"chevron.down").font(.title2)};Spacer();Text("再生中").font(.caption.weight(.medium)).foregroundStyle(.secondary);Spacer();Menu{Button("再生キューを保存"){name="";savePlaylist=true};Button("音声を追加"){select=true}}label:{Image(systemName:"ellipsis").font(.title2)}}
                    if let f=s.current{
                        CoverView(url:s.cover(for:f),size:min(g.size.width-48,g.size.height*0.44,390)).frame(maxWidth:.infinity)
                        VStack(alignment:.leading,spacing:5){
                            Text(f.name).font(.title2.bold()).lineLimit(3);Text(s.work(f.workID)?.title ?? "").foregroundStyle(.secondary).lineLimit(2)
                        }
                        VStack(spacing:4){
                            Slider(value:Binding(get:{dragging ?? min(s.elapsed,max(s.duration,1))},set:{dragging=$0}),in:0...max(s.duration,1),onEditingChanged:{edit in if !edit,let v=dragging{s.seek(v);dragging=nil}}).tint(.white)
                            HStack{Text(durationText(dragging ?? s.elapsed));Spacer();Text(durationText(s.duration))}.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        HStack{
                            Button{s.previous()}label:{Image(systemName:"backward.end.fill").font(.title2)}.accessibilityLabel("前の音声")
                            Spacer()
                            Button{s.skip(-10)}label:{Image(systemName:"gobackward.10").font(.title2)}.accessibilityLabel("10秒戻る")
                            Spacer()
                            Button{s.toggle()}label:{Image(systemName:s.playing ? "pause.fill":"play.fill").font(.system(size:30,weight:.semibold)).frame(width:66,height:66).background(.white).foregroundStyle(.black).clipShape(Circle())}.accessibilityLabel("再生・停止")
                            Spacer()
                            Button{s.skip(10)}label:{Image(systemName:"goforward.10").font(.title2)}.accessibilityLabel("10秒進む")
                            Spacer()
                            Button{s.next()}label:{Image(systemName:"forward.end.fill").font(.title2)}.accessibilityLabel("次の音声")
                        }
                        HStack{
                            Button{s.toggleShuffle()}label:{Image(systemName:"shuffle").foregroundStyle(s.state.queue.shuffle ? Color.white:Color.gray).padding(10).background(s.state.queue.shuffle ? Color(white:0.18):.clear).clipShape(Circle())}.accessibilityLabel("シャッフル")
                            Spacer()
                            Button{s.cycleRepeat()}label:{HStack(spacing:4){Image(systemName:s.state.queue.repeatMode == .one ? "repeat.1":"repeat");Text(s.state.queue.repeatMode.title).font(.caption)}.foregroundStyle(s.state.queue.repeatMode == .off ? Color.gray:Color.white)}.accessibilityLabel("リピート")
                            Spacer();Button{select=true}label:{Image(systemName:"text.badge.plus")}.accessibilityLabel("追加")
                            Spacer();Button{queue=true}label:{Image(systemName:"music.note.list")}.accessibilityLabel("再生キュー")
                        }.font(.title3)
                    }else{Text("音声なし").foregroundStyle(.secondary)}
                }.padding(24)
            }
        }.background(.black).preferredColorScheme(.dark)
        .sheet(isPresented:$queue){QueueView()}
        .sheet(isPresented:$select){SelectTracksView(initial:[])}
        .alert("再生キューを保存",isPresented:$savePlaylist){TextField("名前",text:$name);Button("保存"){s.addPlaylist(name,s.state.queue.entries.map(\.trackID))};Button("キャンセル",role:.cancel){}}
    }
}
struct QueueView:View {
    @EnvironmentObject var s:LoopStore
    @Environment(\.dismiss) private var dismiss
    @State private var add=false
    @State private var save=false
    @State private var name=""
    var body:some View{
        NavigationStack{List{
            Section{
                ForEach(s.state.queue.entries){e in
                    HStack{
                        Button{s.selectQueue(e.id)}label:{
                            HStack{Image(systemName:s.state.queue.currentID==e.id ? "waveform":"music.note").foregroundStyle(s.state.queue.currentID==e.id ? Color.white:Color.gray);Text(s.file(e.trackID)?.name ?? "削除済み").lineLimit(2);Spacer()}
                        }.buttonStyle(.plain)
                        Button{s.removeQueue(e.id)}label:{Image(systemName:"minus.circle").foregroundStyle(.secondary)}.buttonStyle(.borderless)
                    }
                }.onMove{from,to in s.moveQueue(from,to)}
            }header:{Text("ドラッグで順番変更")}
        }.environment(\.editMode,.constant(.active)).scrollContentBackground(.hidden).background(.black).navigationTitle("再生キュー").navigationBarTitleDisplayMode(.inline).toolbar{
            ToolbarItem(placement:.topBarLeading){Button("閉じる"){dismiss()}}
            ToolbarItem(placement:.topBarTrailing){Menu{Button("音声を追加"){add=true};Button("プレイリストに保存"){name="";save=true}}label:{Image(systemName:"ellipsis.circle")}}
        }}
        .sheet(isPresented:$add){SelectTracksView(initial:[])}
        .alert("プレイリスト名",isPresented:$save){TextField("名前",text:$name);Button("保存"){s.addPlaylist(name,s.state.queue.entries.map(\.trackID))};Button("キャンセル",role:.cancel){}}
    }
}
struct PlaylistsView:View {
    @EnvironmentObject var s:LoopStore
    @State private var create=false
    @State private var name=""
    var body:some View{
        List{
            if s.state.playlists.isEmpty{Text("プレイリストがありません").foregroundStyle(.secondary)}
            ForEach(s.state.playlists){p in NavigationLink{PlaylistDetail(id:p.id)}label:{HStack{Image(systemName:"music.note.list").font(.title2);VStack(alignment:.leading){Text(p.title);Text("\(p.trackIDs.count) 件 · "+durationText(p.trackIDs.reduce(0){$0+(s.file($1)?.duration ?? 0)})).font(.caption).foregroundStyle(.secondary)}}}}
                .onDelete{s.state.playlists.remove(atOffsets:$0);s.save()}
        }.scrollContentBackground(.hidden).background(.black).navigationTitle("プレイリスト")
        .toolbar{Button{create=true;name=""}label:{Image(systemName:"plus.circle").font(.title2)}}
        .alert("新規プレイリスト",isPresented:$create){TextField("名前",text:$name);Button("作成"){s.addPlaylist(name,[])};Button("キャンセル",role:.cancel){}}
    }
}
struct PlaylistDetail:View {
    @EnvironmentObject var s:LoopStore
    let id:UUID
    @State private var adding=false
    @State private var rename=false
    @State private var title=""
    var p:Playlist?{s.state.playlists.first{$0.id==id}}
    var body:some View{
        List{
            if let p=p{
                Section{
                    Button{s.play(p.trackIDs)}label:{Label("再生",systemImage:"play.fill")}
                    Button{s.add(p.trackIDs)}label:{Label("再生キューに追加",systemImage:"text.badge.plus")}
                    Button{adding=true}label:{Label("音声を追加",systemImage:"plus")}
                }
                Section("トラック"){
                    ForEach(Array(p.trackIDs.enumerated()),id:\.offset){i,id in
                        if let f=s.file(id){Button{s.play(Array(p.trackIDs.dropFirst(i)))}label:{FileRow(file:f,subtitle:s.work(f.workID)?.title ?? "")}.buttonStyle(.plain)}
                    }.onMove{from,to in if let j=s.state.playlists.firstIndex(where:{$0.id==id}){s.state.playlists[j].trackIDs.move(fromOffsets:from,toOffset:to);s.save()}}
                    .onDelete{offset in if let j=s.state.playlists.firstIndex(where:{$0.id==id}){s.state.playlists[j].trackIDs.remove(atOffsets:offset);s.save()}}
                }
            }
        }.scrollContentBackground(.hidden).background(.black).navigationTitle(p?.title ?? "プレイリスト").toolbar{
            ToolbarItem(placement:.topBarTrailing){EditButton()}
            ToolbarItem(placement:.topBarTrailing){Menu{Button("名前変更"){title=p?.title ?? "";rename=true};Button("複製"){if let p=p{s.addPlaylist(p.title+" コピー",p.trackIDs)}}}label:{Image(systemName:"ellipsis.circle")}}
        }
        .sheet(isPresented:$adding){PlaylistAddView(playlistID:id)}
        .alert("名前変更",isPresented:$rename){TextField("名前",text:$title);Button("保存"){if !title.isEmpty,let i=s.state.playlists.firstIndex(where:{$0.id==id}){s.state.playlists[i].title=title;s.save()}};Button("キャンセル",role:.cancel){}}
    }
}
struct PlaylistAddView:View {
    @EnvironmentObject var s:LoopStore
    @Environment(\.dismiss) private var dismiss
    let playlistID:UUID
    @State private var ids:[UUID]=[]
    @State private var search=""
    var body:some View{NavigationStack{
        List{ForEach(s.state.files.filter{$0.kind == .audio && (search.isEmpty || $0.path.localizedCaseInsensitiveContains(search))}.sorted{natural($0.path,$1.path)}){f in HStack{
            Button{ids.append(f.id)}label:{HStack{FileRow(file:f,subtitle:s.work(f.workID)?.title ?? "");Text(ids.enumerated().filter{$0.element==f.id}.map{String($0.offset+1)}.joined(separator:",")).font(.caption).foregroundStyle(.secondary);Image(systemName:"plus.circle")}}.buttonStyle(.plain)
            if ids.contains(f.id){Button{if let i=ids.lastIndex(of:f.id){ids.remove(at:i)}}label:{Image(systemName:"minus.circle")}.buttonStyle(.borderless)}
        }}}
        .searchable(text:$search).navigationTitle("音声を追加").toolbar{ToolbarItem(placement:.topBarLeading){Button("閉じる"){dismiss()}};ToolbarItem(placement:.topBarTrailing){Button("追加 (\(ids.count))"){s.appendPlaylist(playlistID,ids);dismiss()}.disabled(ids.isEmpty)}}
    }}
}

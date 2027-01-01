import Foundation
import SwiftUI
import AVFoundation
import MediaPlayer
import UIKit
import ImageIO

@MainActor final class LoopStore: NSObject, ObservableObject {
    @Published var state=LibraryState()
    @Published var playing=false
    @Published var elapsed:Double=0
    @Published var duration:Double=0
    @Published var importProgress:Double=0
    @Published var importMessage=""
    @Published var importing=false
    @Published var alert:String?
    @Published var videoURL:URL?
    let root:URL
    let fm=FileManager.default
    private var player:AVAudioPlayer?
    private var ticker:Timer?
    private var control:ImportControl?
    private var lastSaved=0
    private var resumeAfterInterruption=false
    private var restoreAttempted=false
    private var storageReadable=true
    private var metadataURL:URL { root.appendingPathComponent("library.json") }
    override init() {
        let base=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first!
        root=base.appendingPathComponent("LOOP",isDirectory:true)
        super.init()
        do {
            try fm.createDirectory(at:root,withIntermediateDirectories:true)
            // Do not upload private media in automatic device cloud backups.
            var u=root;var v=URLResourceValues();v.isExcludedFromBackup=true;try? u.setResourceValues(v)
            if fm.fileExists(atPath:metadataURL.path) { state=try JSONDecoder().decode(LibraryState.self,from:Data(contentsOf:metadataURL)) }
            elapsed=state.position
            duration=current?.duration ?? 0
        } catch {storageReadable=false;alert="保存データを読み込めません。既存データは上書きしません: "+error.localizedDescription}
        installRemote()
        NotificationCenter.default.addObserver(self,selector:#selector(interruption(_:)),name:AVAudioSession.interruptionNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(routeChange(_:)),name:AVAudioSession.routeChangeNotification,object:nil)
        ticker=Timer.scheduledTimer(withTimeInterval:0.4,repeats:true){[weak self]_ in Task{@MainActor in self?.tick()}}
        repairImportedPaths()
    }
    var current:MediaFile? { guard let i=state.queue.currentIndex else{return nil};return file(state.queue.entries[i].trackID) }
    func file(_ id:UUID)->MediaFile? { state.files.first{$0.id==id} }
    func work(_ id:UUID)->Work? { state.works.first{$0.id==id} }
    func url(_ f:MediaFile)->URL {root.appendingPathComponent(f.workID.uuidString,isDirectory:true).appendingPathComponent(f.path)}
    func cover(_ w:Work)->URL? { w.coverID.flatMap(file).map(url) }
    func cover(for f:MediaFile)->URL? {work(f.workID).flatMap(cover)}
    private func repairImportedPaths(){
        guard storageReadable else{return}
        let snapshots=state.works.compactMap{ w -> (Work,[MediaFile])? in
            let assets=state.files.filter{$0.workID==w.id}
            return assets.contains{!fm.fileExists(atPath:url($0).path)} ? (w,assets):nil
        }
        guard !snapshots.isEmpty else{return}
        Task {
            var changed=false
            for (w,assets) in snapshots {
                let folder=root.appendingPathComponent(w.id.uuidString,isDirectory:true)
                let job=Task.detached(priority:.utility) {
                    try Importer.repairPaths(folder,files:assets)
                }
                guard let result=try? await job.value else{continue}
                guard !result.paths.isEmpty, let index=state.works.firstIndex(where:{$0.id==w.id}) else{continue}
                // Do not overwrite paths that the user changed while repair ran.
                let currentFiles=state.files.filter{$0.workID==w.id}
                let unchanged=currentFiles.count==assets.count && currentFiles.allSatisfy{ f in
                    assets.contains{$0.id==f.id && $0.path==f.path && $0.digest==f.digest}
                }
                guard unchanged, state.works[index].folders==w.folders else{continue}
                for i in state.files.indices where state.files[i].workID==w.id {
                    if let path=result.paths[state.files[i].id],
                       fm.fileExists(atPath:folder.appendingPathComponent(path).path) {
                        state.files[i].path=path;changed=true
                    }
                }
                state.works[index].folders=result.folders
            }
            if changed{save()}
        }
    }
    func bytes(_ id:UUID)->Int64 {state.files.filter{$0.workID==id}.reduce(0){$0+$1.bytes}}
    var totalBytes:Int64{state.files.reduce(0){$0+$1.bytes}}
    func persist() throws {
        guard storageReadable else{throw ImportError("既存の保存データが読み込めないため、書き込みを停止しています")}
        state.position=elapsed
        let data=try JSONEncoder().encode(state)
        try data.write(to:metadataURL,options:.atomic)
    }
    func save(){do{try persist()}catch{alert="保存できません: "+error.localizedDescription}}
    func startImport(_ urls:[URL]) {
        guard !urls.isEmpty else{return}
        guard storageReadable else{alert="保存データが読み込めないため、取り込みを停止しています";return}
        guard !importing else{alert="取り込み中です。完了後にもう一度選択してください。";return}
        importing=true;importProgress=0;importMessage="準備中"
        let ctl=ImportControl{[weak self] p,m in Task{@MainActor in self?.importProgress=p;self?.importMessage=m}}
        control=ctl
        Task {
            var notices:[String]=[]
            for u in urls {
                if ctl.cancelled {break}
                do {
                    let r=try await Task.detached(priority:.userInitiated){[root] in try Importer.prepare(u,root:root,control:ctl)}.value
                    if ctl.cancelled {try? fm.removeItem(at:r.staging);break}
                    let duplicate=state.works.contains { w in
                        let oldFiles=state.files.filter{$0.workID==w.id}.map{$0.path+"\u{0}"+$0.digest}.sorted()
                        let newFiles=r.files.map{$0.path+"\u{0}"+$0.digest}.sorted()
                        return oldFiles==newFiles
                    }
                    if duplicate {
                        try? fm.removeItem(at:r.staging)
                        notices.append(r.work.title+"：登録済み")
                        // Duplicate archives are retained: a copy may be valuable if the prior work was edited.
                        continue
                    }
                    let old=state
                    let final=root.appendingPathComponent(r.work.id.uuidString,isDirectory:true)
                    try fm.moveItem(at:r.staging,to:final)
                    do{
                        // Confirm paths after the final move before committing metadata
                        // and before allowing deletion of the user's original archive.
                        try Importer.verifyStoredFiles(final,files:r.files)
                        state.works.append(r.work);state.files += r.files
                        try persist()
                    }catch{state=old;try? fm.removeItem(at:final);throw error}
                    if r.isArchive {
                        importMessage="登録完了・元ファイルを確認中"
                        let deleted=await Task.detached{Importer.deleteOriginal(r.original,expectedDigest:r.work.sourceDigest)}.value
                        if !deleted {notices.append(r.work.title+"：元ファイルは権限等により残っています")}
                    }
                } catch { notices.append(u.lastPathComponent+"： "+error.localizedDescription) }
            }
            importing=false;control=nil;importProgress=1
            if ctl.cancelled{notices.append("取り込みをキャンセルしました")}
            if !notices.isEmpty{alert=notices.joined(separator:"\n")}
        }
    }
    func cancelImport(){control?.cancel()}
    func recordHistory(){
        guard !state.queue.entries.isEmpty else{return}
        state.history.insert(HistoryItem(queue:state.queue,position:elapsed),at:0)
        if state.history.count>10{state.history=Array(state.history.prefix(10))}
        save()
    }
    func play(_ ids:[UUID]){
        let valid=ids.filter{file($0)?.kind == .audio}
        guard !valid.isEmpty else{return}
        state.queue.replace(valid);elapsed=0
        loadCurrent(autoPlay:true,position:0)
        recordHistory()
    }
    func add(_ ids:[UUID],next:Bool=false){
        let valid=ids.filter{file($0)?.kind == .audio}
        state.queue.add(valid,next:next);save()
    }
    func selectQueue(_ id:UUID){
        guard state.queue.entries.contains(where:{$0.id==id})else{return}
        state.queue.currentID=id;loadCurrent(autoPlay:true,position:0);save()
    }
    func restoreHistory(_ h:HistoryItem){
        state.queue=h.queue
        state.queue.entries.removeAll{file($0.trackID)==nil}
        if state.queue.currentIndex==nil{state.queue.currentID=state.queue.entries.first?.id}
        loadCurrent(autoPlay:true,position:h.position);recordHistory()
    }
    func loadCurrent(autoPlay:Bool,position:Double){
        restoreAttempted=true
        player?.stop();player=nil;playing=false
        guard let f=current else{elapsed=0;duration=0;nowPlaying();return}
        do{
            let session=AVAudioSession.sharedInstance()
            try session.setCategory(.playback,mode:.default)
            if autoPlay {try session.setActive(true)}
            let p=try AVAudioPlayer(contentsOf:url(f));p.delegate=self;p.prepareToPlay()
            player=p;duration=p.duration
            p.currentTime=min(max(0,position),max(0,p.duration-0.05));elapsed=p.currentTime
            if let j=state.files.firstIndex(where:{$0.id==f.id}){state.files[j].duration=duration}
            if autoPlay{playing=p.play();if playing{countPlay(f.id)}}
            nowPlaying();save()
        }catch{
            let e=error as NSError
            let exists=fm.fileExists(atPath:url(f).path)
            alert="再生できません: "+f.name+"\n"+e.localizedDescription+"\n保存ファイル: "+(exists ? "存在する":"見つからない")+"\n"+e.domain+" "+String(e.code)
            nowPlaying();save()
        }
    }
    func countPlay(_ id:UUID){if let i=state.files.firstIndex(where:{$0.id==id}){state.files[i].playCount+=1}}
    func toggle(){
        if playing{pause();return}
        guard current != nil else{return}
        if player==nil || !restoreAttempted {loadCurrent(autoPlay:true,position:elapsed);return}
        do{try AVAudioSession.sharedInstance().setCategory(.playback);try AVAudioSession.sharedInstance().setActive(true)
            if let p=player {if p.currentTime>=p.duration-0.05{p.currentTime=0};playing=p.play()}
            nowPlaying();save()
        }catch{alert=error.localizedDescription}
    }
    func pause(){player?.pause();playing=false;elapsed=player?.currentTime ?? elapsed;if let id=current?.id,let i=state.files.firstIndex(where:{$0.id==id}){state.files[i].position=elapsed};nowPlaying();save()}
    func seek(_ t:Double){
        if player==nil && current != nil{loadCurrent(autoPlay:false,position:t)}
        elapsed=max(0,min(t,duration));player?.currentTime=elapsed;nowPlaying();save()
    }
    func skip(_ n:Double){seek(elapsed+n)}
    func next(automatic:Bool=false){
        if state.queue.next(automatic:automatic) != nil{loadCurrent(autoPlay:true,position:0)}
        else{player?.stop();playing=false;elapsed=duration;nowPlaying();save()}
    }
    func previous(){
        if elapsed>3{seek(0)}
        else if state.queue.previous() != nil{loadCurrent(autoPlay:true,position:0)}
    }
    func removeQueue(_ id:UUID){
        guard let i=state.queue.entries.firstIndex(where:{$0.id==id})else{return}
        let wasCurrent=state.queue.currentID==id, wasPlaying=playing
        state.queue.entries.remove(at:i)
        if wasCurrent {state.queue.currentID=state.queue.entries.isEmpty ? nil : state.queue.entries[min(i,state.queue.entries.count-1)].id;loadCurrent(autoPlay:wasPlaying,position:0)}
        save()
    }
    func moveQueue(_ from:IndexSet,_ to:Int){state.queue.entries.move(fromOffsets:from,toOffset:to);save()}
    func cycleRepeat(){state.queue.repeatMode=RepeatMode(rawValue:(state.queue.repeatMode.rawValue+1)%3) ?? .off;save()}
    func toggleShuffle(){state.queue.shuffle.toggle();state.queue.visited=[];save()}
    func tick(){
        if let p=player,playing{elapsed=p.currentTime
            if Int(elapsed)/5 != lastSaved{
                lastSaved=Int(elapsed)/5
                if let id=current?.id,let i=state.files.firstIndex(where:{$0.id==id}){state.files[i].position=elapsed}
                if !state.history.isEmpty{state.history[0].queue=state.queue;state.history[0].position=elapsed}
                save()
            }
        }
    }
    func nowPlaying(){
        guard let f=current else{MPNowPlayingInfoCenter.default().nowPlayingInfo=nil;return}
        var info:[String:Any]=[
            MPMediaItemPropertyTitle:state.hideMetadata ? "音声再生中":f.name,
            MPNowPlayingInfoPropertyElapsedPlaybackTime:elapsed,
            MPMediaItemPropertyPlaybackDuration:duration,
            MPNowPlayingInfoPropertyPlaybackRate:playing ? 1.0:0.0
        ]
        if !state.hideMetadata {
            info[MPMediaItemPropertyAlbumTitle]=work(f.workID)?.title
            if let u=cover(for:f),let img=coverThumbnail(u,maxPixels:768){info[MPMediaItemPropertyArtwork]=MPMediaItemArtwork(boundsSize:img.size){_ in img}}
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo=info
    }
    private func installRemote(){
        let c=MPRemoteCommandCenter.shared()
        c.playCommand.addTarget{[weak self]_ in Task{@MainActor in if self?.playing==false{self?.toggle()}};return .success}
        c.pauseCommand.addTarget{[weak self]_ in Task{@MainActor in self?.pause()};return .success}
        c.togglePlayPauseCommand.addTarget{[weak self]_ in Task{@MainActor in self?.toggle()};return .success}
        c.nextTrackCommand.addTarget{[weak self]_ in Task{@MainActor in self?.next()};return .success}
        c.previousTrackCommand.addTarget{[weak self]_ in Task{@MainActor in self?.previous()};return .success}
        c.skipForwardCommand.preferredIntervals=[10];c.skipBackwardCommand.preferredIntervals=[10]
        c.skipForwardCommand.addTarget{[weak self]_ in Task{@MainActor in self?.skip(10)};return .success}
        c.skipBackwardCommand.addTarget{[weak self]_ in Task{@MainActor in self?.skip(-10)};return .success}
        c.changePlaybackPositionCommand.addTarget{[weak self] e in guard let e=e as? MPChangePlaybackPositionCommandEvent else{return .commandFailed};Task{@MainActor in self?.seek(e.positionTime)};return .success}
    }
    @objc private func interruption(_ n:Notification){
        guard let raw=n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,let type=AVAudioSession.InterruptionType(rawValue:raw) else{return}
        if type == .began{resumeAfterInterruption=playing;pause()}
        else if resumeAfterInterruption{let options=AVAudioSession.InterruptionOptions(rawValue:n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0);resumeAfterInterruption=false;if options.contains(.shouldResume){toggle()}}
    }
    @objc private func routeChange(_ n:Notification){if let v=n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,v==AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue{pause()}}
    // Stable UUIDs preserve playlist links on rename and move.
    func renameWork(_ id:UUID,_ title:String){if let i=state.works.firstIndex(where:{$0.id==id}),!title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{state.works[i].title=title;save()}}
    func setWorkTags(_ id:UUID,_ tags:String){if let i=state.works.firstIndex(where:{$0.id==id}){state.works[i].tags=tags.split(separator:",").map{String($0).trimmingCharacters(in:.whitespaces)};save()}}
    func toggleFavoriteWork(_ id:UUID){if let i=state.works.firstIndex(where:{$0.id==id}){state.works[i].favorite.toggle();save()}}
    func toggleFavorite(_ id:UUID){if let i=state.files.firstIndex(where:{$0.id==id}){state.files[i].favorite.toggle();save()}}
    func setTags(_ id:UUID,_ tags:String){if let i=state.files.firstIndex(where:{$0.id==id}){state.files[i].tags=tags.split(separator:",").map{String($0).trimmingCharacters(in:.whitespaces)};save()}}
    func setCover(_ workID:UUID,_ id:UUID?){if let i=state.works.firstIndex(where:{$0.id==workID}){state.works[i].coverID=id;save()}}
    func validName(_ name:String)->Bool{!name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\") && !name.contains("\0")}
    func makeFolder(_ wid:UUID,_ parent:String,_ name:String){
        guard validName(name),let i=state.works.firstIndex(where:{$0.id==wid})else{alert="フォルダ名が無効です";return}
        let p=parent.isEmpty ? name:parent+"/"+name
        do{try fm.createDirectory(at:root.appendingPathComponent(wid.uuidString).appendingPathComponent(p),withIntermediateDirectories:false);state.works[i].folders.append(p);save()}catch{alert=error.localizedDescription}
    }
    func createWork(_ name:String){guard validName(name)else{return};let w=Work(title:name);do{try fm.createDirectory(at:root.appendingPathComponent(w.id.uuidString),withIntermediateDirectories:false);state.works.append(w);save()}catch{alert=error.localizedDescription}}
    func moveFile(_ id:UUID,to wid:UUID,folder:String,newName:String?=nil){
        guard let i=state.files.firstIndex(where:{$0.id==id}) else{return}
        let f=state.files[i],name=newName ?? f.name
        guard validName(name),work(wid) != nil,folder.isEmpty || work(wid)?.folders.contains(folder)==true else{alert="保存先が無効です";return}
        let dest=folder.isEmpty ? name:folder+"/"+name
        if wid==f.workID && dest==f.path{return}
        var new=f;new.workID=wid;new.path=dest
        do {
            try fm.moveItem(at:url(f),to:url(new));state.files[i]=new
            if wid != f.workID,let j=state.works.firstIndex(where:{$0.id==f.workID}),state.works[j].coverID==id{state.works[j].coverID=nil}
            save()
        } catch{alert="移動できません: "+error.localizedDescription}
    }
    func moveFolder(_ wid:UUID,_ old:String,to target:UUID,parent:String,newName:String?=nil){
        guard let i=state.works.firstIndex(where:{$0.id==wid}),let j=state.works.firstIndex(where:{$0.id==target}),state.works[i].folders.contains(old) else{return}
        let name=newName ?? (old as NSString).lastPathComponent
        guard validName(name) else{return}
        let dest=parent.isEmpty ? name:parent+"/"+name
        if wid==target && (dest==old || dest.hasPrefix(old+"/")){return}
        if !parent.isEmpty && !state.works[j].folders.contains(parent){return}
        let a=root.appendingPathComponent(wid.uuidString).appendingPathComponent(old)
        let b=root.appendingPathComponent(target.uuidString).appendingPathComponent(dest)
        do{
            try fm.moveItem(at:a,to:b)
            let paths=state.works[i].folders.filter{$0==old || $0.hasPrefix(old+"/")}
            state.works[i].folders.removeAll{$0==old || $0.hasPrefix(old+"/")}
            state.works[j].folders += paths.map{dest+String($0.dropFirst(old.count))}
            for k in state.files.indices where state.files[k].workID==wid && state.files[k].path.hasPrefix(old+"/"){
                let id=state.files[k].id
                state.files[k].workID=target;state.files[k].path=dest+String(state.files[k].path.dropFirst(old.count))
                if wid != target && state.works[i].coverID==id{state.works[i].coverID=nil}
            }
            save()
        }catch{alert=error.localizedDescription}
    }
    func deleteFiles(_ ids:[UUID]){
        let set=Set(ids)
        let currentRemoved=current.map{set.contains($0.id)} ?? false
        let wasPlaying=playing
        if currentRemoved{pause();player=nil}
        var removed=Set<UUID>()
        for f in state.files where set.contains(f.id){do{try fm.removeItem(at:url(f));removed.insert(f.id)}catch{alert=error.localizedDescription}}
        state.files.removeAll{removed.contains($0.id)}
        for i in state.works.indices {if let id=state.works[i].coverID,removed.contains(id){state.works[i].coverID=nil}}
        for i in state.playlists.indices{state.playlists[i].trackIDs.removeAll{removed.contains($0)}}
        state.queue.entries.removeAll{removed.contains($0.trackID)}
        if currentRemoved{state.queue.currentID=state.queue.entries.first?.id;loadCurrent(autoPlay:wasPlaying && !state.queue.entries.isEmpty,position:0)}
        save()
    }
    func deleteFolder(_ wid:UUID,_ path:String){
        deleteFiles(state.files.filter{$0.workID==wid && $0.path.hasPrefix(path+"/")}.map(\.id))
        guard !state.files.contains(where:{$0.workID==wid && $0.path.hasPrefix(path+"/")})else{return}
        do{try fm.removeItem(at:root.appendingPathComponent(wid.uuidString).appendingPathComponent(path));if let i=state.works.firstIndex(where:{$0.id==wid}){state.works[i].folders.removeAll{$0==path || $0.hasPrefix(path+"/")}};save()}catch{alert=error.localizedDescription}
    }
    func deleteWork(_ wid:UUID){
        guard storageReadable,work(wid) != nil else{return}
        let folder=root.appendingPathComponent(wid.uuidString,isDirectory:true)
        let removed=Set(state.files.filter{$0.workID==wid}.map(\.id))
        let currentRemoved=current?.workID==wid
        let wasPlaying=playing, oldPosition=elapsed
        if currentRemoved{player?.stop();player=nil;playing=false}
        // Delete the exact app-owned work directory, not individual stored paths.
        // Missing metadata targets must not block deletion of the entire work.
        do{try fm.removeItem(at:folder)}
        catch{
            let e=error as NSError
            let missing=e.domain==NSCocoaErrorDomain &&
                (e.code==NSFileNoSuchFileError || e.code==NSFileReadNoSuchFileError) &&
                !fm.fileExists(atPath:folder.path)
            if !missing {
                if currentRemoved{loadCurrent(autoPlay:wasPlaying,position:oldPosition)}
                alert="作品フォルダを削除できません: "+e.localizedDescription+" ("+e.domain+" "+String(e.code)+")"
                return
            }
        }
        state.files.removeAll{$0.workID==wid}
        state.works.removeAll{$0.id==wid}
        for i in state.works.indices {
            if let id=state.works[i].coverID,removed.contains(id){state.works[i].coverID=nil}
        }
        for i in state.playlists.indices{state.playlists[i].trackIDs.removeAll{removed.contains($0)}}
        var q=state.queue
        q.entries.removeAll{removed.contains($0.trackID)}
        let surviving=Set(q.entries.map(\.id))
        q.visited.formIntersection(surviving)
        if q.currentIndex==nil{q.currentID=q.entries.first?.id}
        state.queue=q
        state.history=state.history.compactMap{ item in
            var h=item
            h.queue.entries.removeAll{removed.contains($0.trackID)}
            guard !h.queue.entries.isEmpty else{return nil}
            let remaining=Set(h.queue.entries.map(\.id))
            h.queue.visited.formIntersection(remaining)
            if h.queue.currentIndex==nil{h.queue.currentID=h.queue.entries.first?.id;h.position=0}
            return h
        }
        if currentRemoved{loadCurrent(autoPlay:wasPlaying && !state.queue.entries.isEmpty,position:0)}
        save()
    }
    func addPlaylist(_ name:String,_ ids:[UUID]){guard !name.trimmingCharacters(in:.whitespaces).isEmpty else{return};state.playlists.append(Playlist(title:name,trackIDs:ids.filter{file($0)?.kind == .audio}));save()}
    func appendPlaylist(_ id:UUID,_ ids:[UUID]){if let i=state.playlists.firstIndex(where:{$0.id==id}){state.playlists[i].trackIDs += ids.filter{file($0)?.kind == .audio};save()}}
}
extension LoopStore: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player:AVAudioPlayer,successfully flag:Bool){
        Task{@MainActor [weak self] in guard let self=self,self.player === player else{return};if flag{self.next(automatic:true)}else{self.pause();self.alert="再生が中断されました"}}
    }
}

import Foundation
import SwiftUI
import AVFoundation
import MediaPlayer
import UIKit
import ImageIO
import CoreMedia
import MediaToolbox
import CryptoKit
#if canImport(Speech)
import Speech
#endif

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
    @Published private(set) var miniPlayerHidden=UserDefaults.standard.bool(forKey:"loop.mini.hidden")
    let transcription=LoopTranscriptionManager()
    let streamTranscription=StreamTranscriptManager()
    weak var dlsiteSession:LOOPDLsitePreview?
    let root:URL
    @Published private(set) var externalLibrary=false
    @Published private(set) var storageMoving=false
    @Published private(set) var restartRequired=false
    @Published private(set) var storageProblem:String?
    @Published private(set) var migrationMessage=""
    @Published private(set) var migrationProgress:Double=0
    private var storageScope:URL?
    @Published private var repairRunning=false
    private var migrationControl:ImportControl?
    private var appForeground=false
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
        let internalRoot=base.appendingPathComponent("LOOP",isDirectory:true)
        var chosen=internalRoot
        var scope:URL?
        var startupError:String?
        var renewedRecord:LibraryLocationRecord?
        let saved=UserDefaults.standard.data(forKey:IndependentLibrary.key)
        if let saved {
            do {
                let record=try JSONDecoder().decode(LibraryLocationRecord.self,from:saved)
                var stale=false
                let folder=try URL(resolvingBookmarkData:record.bookmark,options:[],relativeTo:nil,bookmarkDataIsStale:&stale)
                guard folder.startAccessingSecurityScopedResource() else{throw ImportError("フォルダのアクセス許可が切れています。")}
                let candidate=record.inChildFolder ? folder.appendingPathComponent(IndependentLibrary.childName,isDirectory:true):folder
                do {
                    _=try IndependentLibrary.read(candidate)
                    chosen=candidate;scope=folder
                    if stale,let new=try? folder.bookmarkData(options:.minimalBookmark,includingResourceValuesForKeys:nil,relativeTo:nil){
                        renewedRecord=LibraryLocationRecord(bookmark:new,inChildFolder:record.inChildFolder)
                    }
                }catch{folder.stopAccessingSecurityScopedResource();throw error}
            }catch{startupError="保存フォルダを開けません。ファイルを再選択してください。 "+error.localizedDescription}
        }
        root=chosen
        storageScope=scope
        super.init()
        externalLibrary=scope != nil
        if let renewedRecord,let data=try? JSONEncoder().encode(renewedRecord){UserDefaults.standard.set(data,forKey:IndependentLibrary.key)}
        do {
            if let startupError{throw ImportError(startupError)}
            if externalLibrary {state=try IndependentLibrary.read(root)}
            else {
                try fm.createDirectory(at:root,withIntermediateDirectories:true)
                // Exclude only the app-internal private root from device backups.
                var u=root;var v=URLResourceValues();v.isExcludedFromBackup=true;try? u.setResourceValues(v)
                if fm.fileExists(atPath:metadataURL.path){state=try JSONDecoder().decode(LibraryState.self,from:Data(contentsOf:metadataURL))}
            }
            elapsed=state.position
            duration=current?.duration ?? 0
        } catch {storageReadable=false;storageProblem="保存データを読み込めません。既存データは上書きしません: "+error.localizedDescription}
        installRemote()
        NotificationCenter.default.addObserver(self,selector:#selector(interruption(_:)),name:AVAudioSession.interruptionNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(routeChange(_:)),name:AVAudioSession.routeChangeNotification,object:nil)
        ticker=Timer.scheduledTimer(withTimeInterval:0.4,repeats:true){[weak self]_ in Task{@MainActor in self?.tick()}}
        if storageReadable {transcription.configure(root:root){[weak self] id in
            guard let self, let f=self.file(id), f.kind == .audio, self.storageReadable else{return nil}
            return TranscriptSource(id:f.id,digest:f.digest,fileName:f.name,relativePath:f.path,
                                    workTitle:self.work(f.workID)?.title ?? "",url:self.url(f))
        }}
        if storageReadable{streamTranscription.configure(root:root)}
        repairImportedPaths()
    }
    var storageBlocked:Bool{!storageReadable || storageMoving || restartRequired}
    var canChooseStorage:Bool{!storageMoving && !restartRequired && !importing && transcription.activeID == nil && !streamTranscription.busy && !repairRunning}
    func applicationForeground(_ active:Bool){
        appForeground=active
        transcription.setForeground(active && !storageBlocked)
        if !active && !storageBlocked{save()}
    }
    func chooseLibraryFolder(_ selected:URL){
        guard canChooseStorage else{alert="取り込み・文字起こし・修復が終わってから変更してください。";return}
        dlsiteSession?.stopAudio()
        guard selected.startAccessingSecurityScopedResource() else{alert="保存フォルダへのアクセスが許可されませんでした。";return}
        let (target,child)=IndependentLibrary.target(selected)
        do {
            let ownHome=URL(fileURLWithPath:NSHomeDirectory(),isDirectory:true).standardizedFileURL.resolvingSymlinksInPath().path
            let selectedPath=selected.standardizedFileURL.resolvingSymlinksInPath().path
            guard selectedPath != ownHome,!selectedPath.hasPrefix(ownHome+"/") else{
                throw ImportError("LOOP自身のフォルダは選べません。「このiPhone内」の別の保存先を選んでください。")
            }
            let bookmark=try selected.bookmarkData(options:.minimalBookmark,includingResourceValuesForKeys:nil,relativeTo:nil)
            let record=LibraryLocationRecord(bookmark:bookmark,inChildFolder:child)
            let recordData=try JSONEncoder().encode(record)
            if IndependentLibrary.hasMarker(target){
                _=try IndependentLibrary.read(target)
                if storageReadable{pause();try persist()}
                transcription.setForeground(false);player?.stop();player=nil;playing=false
                UserDefaults.standard.set(recordData,forKey:IndependentLibrary.key)
                restartRequired=true
                selected.stopAccessingSecurityScopedResource()
                return
            }
            guard storageReadable else{throw ImportError("以前のLOOP Dataフォルダを選んでください。空のフォルダは新規作成しません。")}
            guard !fm.fileExists(atPath:target.path) else{throw ImportError("LOOP Dataという別のフォルダがあります。別の親フォルダを選んでください。")}
            pause();try persist()
            transcription.setForeground(false);player?.stop();player=nil;playing=false
            storageMoving=true;migrationProgress=0;migrationMessage="移行準備中"
            let ctl=ImportControl{[weak self] value,message in
                Task{@MainActor in self?.migrationProgress=value;self?.migrationMessage=message}
            }
            migrationControl=ctl
            let snapshot=state,source=root
            Task {
                defer{selected.stopAccessingSecurityScopedResource();storageMoving=false;migrationControl=nil}
                do {
                    try await Task.detached(priority:.userInitiated){
                        try IndependentLibrary.copyLibrary(source:source,to:target,state:snapshot,control:ctl)
                    }.value
                    UserDefaults.standard.set(recordData,forKey:IndependentLibrary.key)
                    restartRequired=true
                }catch{
                    alert="移行できませんでした。元のライブラリは残っています。 "+error.localizedDescription
                    transcription.setForeground(appForeground && storageReadable)
                }
            }
        }catch{selected.stopAccessingSecurityScopedResource();alert=error.localizedDescription}
    }
    func cancelMigration(){migrationControl?.cancel()}
    func reopenInternalLibrary(){
        guard canChooseStorage else{return}
        dlsiteSession?.stopAudio()
        // Recovery only: neither external nor internal data is deleted.
        if storageReadable{pause();save()}
        transcription.setForeground(false);player?.stop();player=nil;playing=false
        UserDefaults.standard.removeObject(forKey:IndependentLibrary.key)
        restartRequired=true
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
        repairRunning=true
        Task {
            defer{repairRunning=false}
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
        guard !storageBlocked else{throw ImportError("保存データの書き込みを停止しています")}
        state.position=elapsed
        let data=try JSONEncoder().encode(state)
        try data.write(to:metadataURL,options:.atomic)
    }
    func save(){guard !storageBlocked else{return};do{try persist()}catch{alert="保存できません: "+error.localizedDescription}}
    func startImport(_ urls:[URL], deleteArchiveOnSuccess:Bool=true,
                     completion:((Bool)->Void)?=nil) {
        guard !urls.isEmpty else{completion?(false);return}
        guard !storageBlocked else{alert="保存先を確認してください。";completion?(false);return}
        guard !importing else{alert="取り込み中です。完了後にもう一度選択してください。";completion?(false);return}
        importing=true;importProgress=0;importMessage="準備中"
        let ctl=ImportControl{[weak self] p,m in Task{@MainActor in self?.importProgress=p;self?.importMessage=m}}
        control=ctl
        Task {
            var notices:[String]=[]
            var processed=0
            for u in urls {
                if ctl.cancelled {break}
                do {
                    let r=try await Task.detached(priority:.userInitiated){[root] in try Importer.prepare(u,root:root,control:ctl)}.value
                    if ctl.cancelled {try? fm.removeItem(at:r.staging);break}
                    let duplicate=state.works.contains { w in
                        let existing=state.files.filter{$0.workID==w.id}
                        let oldFiles=existing.map{$0.path+"\u{0}"+$0.digest}.sorted()
                        let newFiles=r.files.map{$0.path+"\u{0}"+$0.digest}.sorted()
                        guard oldFiles==newFiles else{return false}
                        // Do not discard a new download when a prior registration
                        // has missing or moved audio on disk.
                        let folder=root.appendingPathComponent(w.id.uuidString,isDirectory:true)
                        return (try? Importer.verifyStoredFiles(folder,files:existing)) != nil
                    }
                    if duplicate {
                        try? fm.removeItem(at:r.staging)
                        notices.append(r.work.title+"：登録済み")
                        processed += 1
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
                    processed += 1
                    if r.isArchive && deleteArchiveOnSuccess {
                        importMessage="登録完了・元ファイルを確認中"
                        let deleted=await Task.detached{Importer.deleteOriginal(r.original,expectedDigest:r.work.sourceDigest)}.value
                        if !deleted {notices.append(r.work.title+"：元ファイルは権限等により残っています")}
                    }
                } catch { notices.append(u.lastPathComponent+"： "+error.localizedDescription) }
            }
            importing=false;control=nil;importProgress=1
            if ctl.cancelled{notices.append("取り込みをキャンセルしました")}
            if !notices.isEmpty{alert=notices.joined(separator:"\n")}
            completion?(processed == urls.count)
        }
    }
    func cancelImport(){control?.cancel()}
    func recordHistory(){
        guard !state.queue.entries.isEmpty else{return}
        state.history.insert(HistoryItem(queue:state.queue,position:elapsed),at:0)
        if state.history.count>10{state.history=Array(state.history.prefix(10))}
        save()
    }
    func hideMiniPlayer(){
        guard !playing else{return}
        miniPlayerHidden=true;UserDefaults.standard.set(true,forKey:"loop.mini.hidden")
    }
    func revealMiniPlayer(){
        miniPlayerHidden=false;UserDefaults.standard.set(false,forKey:"loop.mini.hidden")
    }
    func play(_ ids:[UUID],ordered:Bool=false){
        guard !storageBlocked else{return}
        let valid=ids.filter{file($0)?.kind == .audio}
        guard !valid.isEmpty else{return}
        if ordered {
            state.queue.shuffle=false
            if state.queue.repeatMode == .one {state.queue.repeatMode = .off}
        }
        state.queue.replace(valid);elapsed=0
        loadCurrent(autoPlay:true,position:0)
        recordHistory()
    }
    func add(_ ids:[UUID],next:Bool=false){
        guard !storageBlocked else{return}
        let valid=ids.filter{file($0)?.kind == .audio}
        state.queue.add(valid,next:next);save()
    }
    func selectQueue(_ id:UUID){
        guard !storageBlocked else{return}
        guard state.queue.entries.contains(where:{$0.id==id})else{return}
        state.queue.currentID=id;loadCurrent(autoPlay:true,position:0);save()
    }
    func restoreHistory(_ h:HistoryItem){
        guard !storageBlocked else{return}
        state.queue=h.queue
        state.queue.entries.removeAll{file($0.trackID)==nil}
        if state.queue.currentIndex==nil{state.queue.currentID=state.queue.entries.first?.id}
        loadCurrent(autoPlay:true,position:h.position);recordHistory()
    }
    func loadCurrent(autoPlay:Bool,position:Double){
        guard !storageBlocked else{return}
        if autoPlay && dlsiteSession?.hasRemoteAudio==true{dlsiteSession?.stopAudio()}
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
            if autoPlay{playing=p.play();if playing{revealMiniPlayer();countPlay(f.id);transcription.playbackStarted(f.id)}}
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
        guard !storageBlocked else{return}
        if playing{pause();return}
        guard current != nil else{return}
        if dlsiteSession?.hasRemoteAudio==true{dlsiteSession?.stopAudio()}
        if player==nil || !restoreAttempted {loadCurrent(autoPlay:true,position:elapsed);return}
        do{try AVAudioSession.sharedInstance().setCategory(.playback);try AVAudioSession.sharedInstance().setActive(true)
            if let p=player {if p.currentTime>=p.duration-0.05{p.currentTime=0};playing=p.play()}
            if playing,let id=current?.id{revealMiniPlayer();transcription.playbackStarted(id)}
            nowPlaying();save()
        }catch{alert=error.localizedDescription}
    }
    func pause(){guard !storageBlocked else{return};player?.pause();playing=false;elapsed=player?.currentTime ?? elapsed;if let id=current?.id,let i=state.files.firstIndex(where:{$0.id==id}){state.files[i].position=elapsed};nowPlaying();save()}
    func seek(_ t:Double){
        guard !storageBlocked else{return}
        if player==nil && current != nil{loadCurrent(autoPlay:false,position:t)}
        elapsed=max(0,min(t,duration));player?.currentTime=elapsed;nowPlaying();save()
    }
    func skip(_ n:Double){seek(elapsed+n)}
    func next(automatic:Bool=false){
        guard !storageBlocked else{return}
        if state.queue.next(automatic:automatic) != nil{loadCurrent(autoPlay:true,position:0)}
        else{player?.stop();playing=false;elapsed=duration;nowPlaying();save()}
    }
    func previous(){
        guard !storageBlocked else{return}
        if elapsed>3{seek(0)}
        else if state.queue.previous() != nil{loadCurrent(autoPlay:true,position:0)}
    }
    func removeQueue(_ id:UUID){
        guard !storageBlocked else{return}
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
        guard !storageBlocked else{return}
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
        if let remote=dlsiteSession,remote.currentAudio != nil{remote.nowPlaying();return}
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
        c.playCommand.addTarget{[weak self]_ in Task{@MainActor in if let remote=self?.dlsiteSession,remote.hasRemoteAudio{remote.resumeAudio()}else if self?.playing==false{self?.toggle()}};return .success}
        c.pauseCommand.addTarget{[weak self]_ in Task{@MainActor in if let remote=self?.dlsiteSession,remote.hasRemoteAudio{remote.pauseAudio()}else{self?.pause()}};return .success}
        c.togglePlayPauseCommand.addTarget{[weak self]_ in Task{@MainActor in if let remote=self?.dlsiteSession,remote.hasRemoteAudio{remote.toggleAudio()}else{self?.toggle()}};return .success}
        c.nextTrackCommand.addTarget{[weak self]_ in Task{@MainActor in if let remote=self?.dlsiteSession,remote.hasRemoteAudio{remote.nextAudio()}else{self?.next()}};return .success}
        c.previousTrackCommand.addTarget{[weak self]_ in Task{@MainActor in if let remote=self?.dlsiteSession,remote.hasRemoteAudio{remote.previousAudio()}else{self?.previous()}};return .success}
        c.skipForwardCommand.preferredIntervals=[10];c.skipBackwardCommand.preferredIntervals=[10]
        c.skipForwardCommand.addTarget{[weak self]_ in Task{@MainActor in if let remote=self?.dlsiteSession,remote.hasRemoteAudio{remote.seekAudio(remote.audioElapsed+10)}else{self?.skip(10)}};return .success}
        c.skipBackwardCommand.addTarget{[weak self]_ in Task{@MainActor in if let remote=self?.dlsiteSession,remote.hasRemoteAudio{remote.seekAudio(remote.audioElapsed-10)}else{self?.skip(-10)}};return .success}
        c.changePlaybackPositionCommand.addTarget{[weak self] e in guard let e=e as? MPChangePlaybackPositionCommandEvent else{return .commandFailed};Task{@MainActor in if let remote=self?.dlsiteSession,remote.hasRemoteAudio{remote.seekAudio(e.positionTime)}else{self?.seek(e.positionTime)}};return .success}
    }
    @objc private func interruption(_ n:Notification){
        guard let raw=n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,let type=AVAudioSession.InterruptionType(rawValue:raw) else{return}
        if let remote=dlsiteSession,remote.hasRemoteAudio {if type == .began{remote.pauseAudio()};return}
        if type == .began{resumeAfterInterruption=playing;pause()}
        else if resumeAfterInterruption{let options=AVAudioSession.InterruptionOptions(rawValue:n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0);resumeAfterInterruption=false;if options.contains(.shouldResume){toggle()}}
    }
    @objc private func routeChange(_ n:Notification){if let v=n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,v==AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue{if let remote=dlsiteSession,remote.hasRemoteAudio{remote.pauseAudio()}else{pause()}}}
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
        transcription.removeResults(for:removed)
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
        transcription.removeResults(for:removed)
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

// MARK: - Local speech-to-text (iOS 26+, no server recognition)

struct TranscriptSource: Sendable {
    let id: UUID
    let digest: String
    let fileName: String
    let relativePath: String
    let workTitle: String
    let url: URL
}

struct TranscriptSegment: Codable, Sendable {
    let start: Double
    let end: Double
    let text: String
    // Optional for schema v1, so old mixed transcripts still decode.
    let channel: String?
    init(start:Double,end:Double,text:String,channel:String?=nil){
        self.start=start;self.end=end;self.text=text;self.channel=channel
    }
    var channelLabel:String{
        switch channel{case "left":return "左";case "right":return "右";case "mono":return "モノラル";default:return "通常"}
    }
}

struct TranscriptOutput: Sendable {
    let duration: Double
    let segments: [TranscriptSegment]
    let mode:String
    let sourceChannels:Int?
    init(duration:Double,segments:[TranscriptSegment],mode:String="mixed",sourceChannels:Int?=nil){
        self.duration=duration;self.segments=segments;self.mode=mode;self.sourceChannels=sourceChannels
    }
}

struct TranscriptDocument: Codable {
    var schemaVersion = 1
    var fileID: UUID
    var sourceDigest: String
    var fileName: String
    var relativePath: String
    var workTitle: String
    var durationSeconds: Double
    var language: String
    var createdAt: String
    var segments: [TranscriptSegment]
    var recognitionMode:String?=nil
    var sourceChannels:Int?=nil

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case fileID = "file_id"
        case sourceDigest = "source_sha256"
        case fileName = "file_name"
        case relativePath = "relative_path"
        case workTitle = "work_title"
        case durationSeconds = "duration_seconds"
        case language
        case createdAt = "created_at"
        case segments
        case recognitionMode = "recognition_mode"
        case sourceChannels = "source_channels"
    }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}


// One channel only: the explicit channel map prevents the converter from
// silently downmixing the opposite channel. PCM is not written to storage.
private final class SelectedChannelConverter {
    let index:Int
    let target:AVAudioFormat
    private var converter:AVAudioConverter?
    private var previous:AVAudioFormat?
    init(index:Int,target:AVAudioFormat){self.index=index;self.target=target}
    func convert(_ input:AVAudioPCMBuffer)throws->AVAudioPCMBuffer{
        guard index>=0,index<Int(input.format.channelCount),
              input.format.sampleRate.isFinite,input.format.sampleRate>0,target.sampleRate>0 else{
            throw ImportError("左右チャンネルを分離できません。")
        }
        if input.format.channelCount==1 && index==0 && input.format==target{return input}
        if previous != input.format{
            guard let c=AVAudioConverter(from:input.format,to:target) else{throw ImportError("音声変換形式に対応していません。")}
            c.channelMap=Array(repeating:NSNumber(value:index),count:Int(target.channelCount))
            c.primeMethod = .none
            converter=c;previous=input.format
        }
        let size=ceil(Double(input.frameLength)*target.sampleRate/input.format.sampleRate)+1024
        guard size.isFinite,size>0,size<=Double(UInt32.max),let converter,
              let out=AVAudioPCMBuffer(pcmFormat:target,frameCapacity:AVAudioFrameCount(size)) else{
            throw ImportError("音声バッファを準備できません。")
        }
        var supplied=false
        var failure:NSError?
        let status=converter.convert(to:out,error:&failure){_,state in
            if supplied{state.pointee = .noDataNow;return nil}
            supplied=true;state.pointee = .haveData;return input
        }
        guard status != .error,failure==nil else{throw ImportError("左右の音声変換に失敗しました。")}
        return out
    }
}

#if compiler(>=6.2) && canImport(Speech)
@available(iOS 26.0, *)
private struct FileChannelSequence:AsyncSequence,@unchecked Sendable{
    typealias Element=AnalyzerInput
    let audio:AVAudioFile
    let converter:SelectedChannelConverter
    func makeAsyncIterator()->Iterator{Iterator(audio:audio,converter:converter)}
    struct Iterator:AsyncIteratorProtocol{
        let audio:AVAudioFile
        let converter:SelectedChannelConverter
        mutating func next() async throws -> AnalyzerInput?{
            while true{
                try Task.checkCancellation()
                guard let buffer=AVAudioPCMBuffer(pcmFormat:audio.processingFormat,frameCapacity:8192) else{
                    throw ImportError("音声バッファを準備できません。")
                }
                try audio.read(into:buffer,frameCount:8192)
                if buffer.frameLength==0{return nil}
                let output=try converter.convert(buffer)
                if output.frameLength>0{return AnalyzerInput(buffer:output)}
            }
        }
    }
}
#endif

enum TranscriptEngine {
    static var available: Bool {
        #if compiler(>=6.2) && canImport(Speech)
        if #available(iOS 26.0, *) { return SpeechTranscriber.isAvailable }
        #endif
        return false
    }

    static func process(_ source: TranscriptSource,separateChannels:Bool,
                        report: @escaping @Sendable (Double?, String) -> Void) async throws -> TranscriptOutput {
        #if compiler(>=6.2) && canImport(Speech)
        if #available(iOS 26.0, *) {
            if separateChannels{return try await analyzeChannels(source,report:report)}
            return try await analyze(source, report: report)
        }
        #endif
        throw ImportError("文字起こしは対応するiOS 26以降の端末と新しいXcodeでビルドしたアプリが必要です。")
    }

    #if compiler(>=6.2) && canImport(Speech)
    @available(iOS 26.0, *)
    private static func analyze(_ source: TranscriptSource,
                                report: @escaping @Sendable (Double?, String) -> Void) async throws -> TranscriptOutput {
        try Task.checkCancellation()
        guard SpeechTranscriber.isAvailable else {throw ImportError("この端末は音声認識モデルに対応していません。")}
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "ja_JP"))
        else {throw ImportError("この端末で日本語の文字起こしを利用できません。")}
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                             reportingOptions: [], attributeOptions: [.audioTimeRange])
        report(nil,"日本語モデルを確認中")
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            report(nil,"日本語モデルをダウンロード中")
            try await request.downloadAndInstall()
        }
        try Task.checkCancellation()
        // A local file is read directly; no microphone or legacy/server recognizer.
        let audio = try AVAudioFile(forReading: source.url)
        let duration = Double(audio.length) / audio.processingFormat.sampleRate
        guard duration.isFinite, duration > 0 else {throw ImportError("音声の長さを取得できません。")}
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        report(0,"文字起こし中")
        return try await withTaskCancellationHandler(operation: {
            async let collected = collect(transcriber, duration: duration, report: report)
            do {
                guard let last = try await analyzer.analyzeSequence(from: audio)
                else {throw ImportError("音声データが空です。")}
                try Task.checkCancellation()
                try await analyzer.finalizeAndFinish(through: last)
                let segments = try await collected
                try Task.checkCancellation()
                return TranscriptOutput(duration: duration, segments: segments)
            } catch {
                await analyzer.cancelAndFinishNow()
                throw error
            }
        }, onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        })
    }

    @available(iOS 26.0, *)
    private static func collect(_ transcriber: SpeechTranscriber, duration: Double,
                                report: @escaping @Sendable (Double?, String) -> Void) async throws -> [TranscriptSegment] {
        var segments: [TranscriptSegment] = []
        var furthest: Double = 0
        for try await result in transcriber.results {
            try Task.checkCancellation()
            guard result.isFinal else {continue}
            let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            let start = result.range.start.seconds
            let end = CMTimeRangeGetEnd(result.range).seconds
            // Do not invent timestamps if the recognition engine supplies an invalid range.
            guard start.isFinite, end.isFinite, end > start else {continue}
            let a = min(duration, max(0, start))
            let b = min(duration, max(a, end))
            if !text.isEmpty, b > a {
                segments.append(TranscriptSegment(start: a, end: b, text: text))
            }
            furthest = max(furthest, b)
            report(min(0.99, furthest/duration),"文字起こし中")
        }
        return segments.sorted { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
    }

    @available(iOS 26.0, *)
    private static func analyzeChannels(_ source:TranscriptSource,report:@escaping @Sendable (Double?,String)->Void)async throws->TranscriptOutput{
        let probe=try AVAudioFile(forReading:source.url)
        let channels=Int(probe.processingFormat.channelCount)
        let duration=Double(probe.length)/probe.processingFormat.sampleRate
        guard duration.isFinite,duration>0 else{throw ImportError("音声の長さを取得できません。")}
        guard channels==1 || channels==2 else{throw ImportError("左右独立認識は1ch・2chの音声に対応しています。通常認識に切り替えてください。")}
        if channels==1{
            let result=try await analyze(source,report:report)
            return TranscriptOutput(duration:result.duration,segments:result.segments.map{TranscriptSegment(start:$0.start,end:$0.end,text:$0.text,channel:"mono")},mode:"mono",sourceChannels:1)
        }
        guard SpeechTranscriber.isAvailable,let locale=await SpeechTranscriber.supportedLocale(equivalentTo:Locale(identifier:"ja_JP")) else{
            throw ImportError("日本語の文字起こしを利用できません。")
        }
        var all=[TranscriptSegment]()
        // Decode one channel at a time to avoid competing on-device models.
        // Both passes begin at the original file's time zero.
        for index in 0..<2 {
            try Task.checkCancellation()
            let label=index==0 ? "left":"right"
            let name=index==0 ? "左":"右"
            report(Double(index)/2,name+"チャンネルを準備中")
            let transcriber=SpeechTranscriber(locale:locale,transcriptionOptions:[],reportingOptions:[],attributeOptions:[.audioTimeRange])
            if let request=try await AssetInventory.assetInstallationRequest(supporting:[transcriber]){
                report(nil,"日本語モデルを取得中");try await request.downloadAndInstall()
            }
            guard let format=await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[transcriber]) else{throw ImportError("認識用音声形式を準備できません。")}
            let audio=try AVAudioFile(forReading:source.url,commonFormat:.pcmFormatFloat32,interleaved:false)
            let sequence=FileChannelSequence(audio:audio,converter:SelectedChannelConverter(index:index,target:format))
            let analyzer=SpeechAnalyzer(modules:[transcriber])
            let output=try await withTaskCancellationHandler(operation:{
                async let collected=collect(transcriber,duration:duration,report:{value,_ in
                    report(value.map{(Double(index)+$0)/2},name+"チャンネルを解析中")
                })
                do{
                    guard let last=try await analyzer.analyzeSequence(sequence) else{throw ImportError("音声データがありません。")}
                    try Task.checkCancellation()
                    try await analyzer.finalizeAndFinish(through:last)
                    return try await collected
                }catch{await analyzer.cancelAndFinishNow();throw error}
            },onCancel:{Task{await analyzer.cancelAndFinishNow()}})
            all += output.map{TranscriptSegment(start:$0.start,end:$0.end,text:$0.text,channel:label)}
        }
        // Overlap across channels is intentional. Never discard similar speech:
        // crosstalk and two speakers are not reliably distinguishable by text alone.
        all.sort{a,b in a.start==b.start ? (a.channel ?? "")<(b.channel ?? "") : a.start<b.start}
        return TranscriptOutput(duration:duration,segments:all,mode:"separate_stereo",sourceChannels:2)
    }
    #endif
}

struct TranscriptExportBatch: Identifiable {
    let id = UUID()
    let folder: URL
    let files: [URL]
}

@MainActor final class LoopTranscriptionManager: ObservableObject {
    @Published private(set) var automatic = UserDefaults.standard.bool(forKey: "loop.transcription.auto")
    @Published private(set) var separateChannels = UserDefaults.standard.object(forKey:"loop.transcription.separate") as? Bool ?? true
    @Published private(set) var pending: [UUID] = []
    @Published private(set) var completed: Set<UUID> = []
    @Published private(set) var failures: [UUID: String] = [:]
    @Published private(set) var activeID: UUID?
    @Published private(set) var activeName = ""
    @Published private(set) var progress: Double?
    @Published private(set) var phase = ""
    @Published private(set) var storageError: String?

    private var directory: URL?
    private var resolve: ((UUID) -> TranscriptSource?)?
    private var foreground = false
    private var worker: Task<TranscriptOutput, Error>?
    private var token: UUID?
    private let fm = FileManager.default

    var available: Bool { TranscriptEngine.available && storageError == nil && directory != nil }

    func configure(root: URL, resolve: @escaping (UUID) -> TranscriptSource?) {
        guard directory == nil else {return}
        self.resolve = resolve
        let location = root.appendingPathComponent(".transcripts", isDirectory: true)
        do {
            try fm.createDirectory(at: location, withIntermediateDirectories: true)
            directory = location
            let settingURL=location.appendingPathComponent("settings.json")
            if let data=try? Data(contentsOf:settingURL),let value=try? JSONDecoder().decode(Bool.self,from:data){automatic=value}
            setAutomatic(automatic)
            if let data=try? Data(contentsOf:location.appendingPathComponent("channel-mode.json")),
               let value=try? JSONDecoder().decode(Bool.self,from:data){separateChannels=value}
            reloadMode()
            saveQueue()
        } catch {
            storageError = error.localizedDescription
            directory = nil
        }
    }

    private var queueURL: URL {
        // Only called when configure has successfully set directory.
        directory!.appendingPathComponent(separateChannels ? "pending-stereo.json":"pending.json")
    }

    private func resultURL(_ id: UUID,mode:Bool?=nil) -> URL? {
        let separated=mode ?? separateChannels
        return directory?.appendingPathComponent(id.uuidString + (separated ? "-stereo.json":".json"),isDirectory:false)
    }

    private func reloadMode(){
        completed=[];failures=[:];pending=[]
        guard let directory else{return}
        let suffix=separateChannels ? "-stereo.json":".json"
        let files=(try? fm.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)) ?? []
        for url in files {
            let name=url.lastPathComponent
            guard name.hasSuffix(suffix),let id=UUID(uuidString:String(name.dropLast(suffix.count))),hasValidRecord(id) else{continue}
            completed.insert(id)
        }
        if let data=try? Data(contentsOf:queueURL),let restored=try? JSONDecoder().decode([UUID].self,from:data){
            var seen=Set<UUID>()
            pending=restored.filter{resolve?($0) != nil && seen.insert($0).inserted && !hasValidRecord($0)}
        }
    }
    var canChangeMode:Bool{worker==nil && pending.isEmpty}
    func setSeparateChannels(_ value:Bool){
        guard canChangeMode,value != separateChannels else{return}
        saveQueue()
        separateChannels=value;UserDefaults.standard.set(value,forKey:"loop.transcription.separate")
        if let directory{
            do{try JSONEncoder().encode(value).write(to:directory.appendingPathComponent("channel-mode.json"),options:.atomic)}
            catch{storageError="文字起こし設定を保存できません。"}
        }
        reloadMode();startNext()
    }

    private func read(_ id: UUID) -> TranscriptDocument? {
        guard let url = resultURL(id), let data = try? Data(contentsOf: url) else {return nil}
        return try? JSONDecoder().decode(TranscriptDocument.self, from: data)
    }

    private func hasValidRecord(_ id: UUID) -> Bool {
        guard let source = resolve?(id), let record = read(id) else {return false}
        return record.fileID == id && record.sourceDigest == source.digest &&
            (!separateChannels || record.recognitionMode=="separate_stereo" || record.recognitionMode=="mono")
    }

    private func saveQueue() {
        guard directory != nil else {return}
        do {try JSONEncoder().encode(pending).write(to: queueURL, options: .atomic)}
        catch {storageError = "解析キューを保存できません: " + error.localizedDescription}
    }

    func setForeground(_ active: Bool) {
        foreground = active
        if active {startNext()}
        // OS may suspend an active job in the background. Its ID stays on disk
        // until completion; a new launch retries that full file, not a partial JSON.
    }

    func setAutomatic(_ enabled: Bool) {
        automatic = enabled
        UserDefaults.standard.set(enabled, forKey: "loop.transcription.auto")
        if let directory {
            do {try JSONEncoder().encode(enabled).write(to:directory.appendingPathComponent("settings.json"),options:.atomic)}
            catch {storageError="文字起こし設定を保存できません: "+error.localizedDescription}
        }
    }

    func playbackStarted(_ id: UUID) {
        guard automatic else {return}
        enqueue([id], manual: false)
    }

    func enqueue(_ ids: [UUID], manual: Bool = true) {
        guard available else {return}
        for id in ids {
            guard resolve?(id) != nil, !pending.contains(id), activeID != id else {continue}
            if completed.contains(id) {
                if hasValidRecord(id) {continue}
                completed.remove(id)
            }
            // Avoid repeating an error on every loop. Manual retry remains available.
            if failures[id] != nil && !manual {continue}
            failures[id] = nil
            pending.append(id)
        }
        saveQueue()
        startNext()
    }

    func stopAll() {
        pending.removeAll()
        worker?.cancel()
        saveQueue()
    }

    func removeResults(for ids: Set<UUID>) {
        guard !ids.isEmpty else {return}
        pending.removeAll { ids.contains($0) }
        if let activeID, ids.contains(activeID) {worker?.cancel()}
        for id in ids {
            for mode in [false,true]{
                if let u=resultURL(id,mode:mode),fm.fileExists(atPath:u.path){
                    do{try fm.removeItem(at:u)}
                    catch{storageError="文字起こしの削除に失敗: "+error.localizedDescription}
                }
                if let directory{
                    let q=directory.appendingPathComponent(mode ? "pending-stereo.json":"pending.json")
                    if let data=try? Data(contentsOf:q),let values=try? JSONDecoder().decode([UUID].self,from:data){
                        try? JSONEncoder().encode(values.filter{$0 != id}).write(to:q,options:.atomic)
                    }
                }
            }
            completed.remove(id)
            failures[id] = nil
        }
        saveQueue()
    }

    func status(_ id: UUID) -> String {
        if completed.contains(id) {return "完了"}
        if activeID == id {return phase.isEmpty ? "処理中" : phase}
        if pending.contains(id) {return "待機中"}
        if failures[id] != nil {return "失敗・再試行可能"}
        return "未処理"
    }

    private func startNext() {
        guard foreground, available, worker == nil else {return}
        while let id = pending.first {
            guard let source = resolve?(id) else {pending.removeFirst();continue}
            if hasValidRecord(id) {completed.insert(id);pending.removeFirst();continue}
            completed.remove(id)
            let jobToken = UUID()
            token = jobToken
            activeID = id
            activeName = source.fileName
            progress = nil
            phase = "準備中"
            saveQueue()
            let report: @Sendable (Double?, String) -> Void = { [weak self] value,message in
                Task { @MainActor [weak self] in
                    guard let self, self.token == jobToken else {return}
                    self.progress = value
                    self.phase = message
                }
            }
            let separate=separateChannels
            let task = Task.detached(priority: .utility) {
                try await TranscriptEngine.process(source,separateChannels:separate,report:report)
            }
            worker = task
            Task { [weak self] in
                do {
                    let output = try await task.value
                    guard let self, self.token == jobToken else {return}
                    // The file might have been renamed, moved or removed while reading.
                    if self.pending.contains(id), let current = self.resolve?(id),
                       current.digest == source.digest, let destination = self.resultURL(id) {
                        var record = TranscriptDocument(fileID: id, sourceDigest: current.digest,
                            fileName: current.fileName, relativePath: current.relativePath,
                            workTitle: current.workTitle, durationSeconds: output.duration,
                            language: "ja-JP", createdAt: ISO8601DateFormatter().string(from: Date()),
                            segments: output.segments)
                        record.schemaVersion=2;record.recognitionMode=output.mode;record.sourceChannels=output.sourceChannels
                        try record.data().write(to: destination, options: .atomic)
                        self.completed.insert(id)
                    }
                    self.finish(id, token: jobToken)
                } catch {
                    guard let self, self.token == jobToken else {return}
                    if self.pending.contains(id), !(error is CancellationError) {
                        self.failures[id] = error.localizedDescription
                    }
                    self.finish(id, token: jobToken)
                }
            }
            return
        }
        saveQueue()
    }

    private func finish(_ id: UUID, token: UUID) {
        guard self.token == token else {return}
        pending.removeAll { $0 == id }
        activeID = nil
        activeName = ""
        progress = nil
        phase = ""
        worker = nil
        self.token = nil
        saveQueue()
        startNext()
    }

    // Export readable names, but keep a separate file for same-name tracks in different folders.
    func export(_ ids: [UUID]) throws -> TranscriptExportBatch {
        let batch = fm.temporaryDirectory.appendingPathComponent("LOOP-JSON-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: batch, withIntermediateDirectories: true)
        var exported: [URL] = []
        var names = Set<String>()
        do {
            for id in ids {
                guard let source = resolve?(id), var record = read(id),
                      record.fileID == id, record.sourceDigest == source.digest else {continue}
                record.fileName = source.fileName
                record.relativePath = source.relativePath
                record.workTitle = source.workTitle
                var stem = ""
                for c in source.fileName {
                    if (stem + String(c)).utf8.count > 160 {break}
                    stem.append(c)
                }
                if stem.isEmpty {stem = "audio"}
                let suffix=separateChannels ? "-stereo.json":".json"
                var name = stem + suffix
                if !names.insert(name.lowercased()).inserted {
                    name = stem + "-" + id.uuidString + suffix
                    guard names.insert(name.lowercased()).inserted else {continue}
                }
                let url = batch.appendingPathComponent(name, isDirectory: false)
                try record.data().write(to: url, options: .atomic)
                exported.append(url)
            }
            guard !exported.isEmpty else {throw ImportError("書き出せる文字起こし結果がありません。")}
            return TranscriptExportBatch(folder: batch, files: exported)
        } catch {
            try? fm.removeItem(at: batch)
            throw error
        }
    }
}

// MARK: - Independent, user-selected library storage

struct LibraryLocationRecord: Codable, Sendable {
    let bookmark: Data
    let inChildFolder: Bool
}

enum IndependentLibrary {
    static let key="loop.independent.library.v1"
    static let childName="LOOP Data"
    static let markerName=".loop-library-v1"
    static let marker=Data("LOOP independent library v1".utf8)
    static let fm=FileManager.default

    static func hasMarker(_ folder:URL)->Bool {
        (try? Data(contentsOf:folder.appendingPathComponent(markerName))) == marker
    }
    static func pathIsSafe(_ path:String)->Bool {
        !path.isEmpty && !path.contains("\\") && !path.contains("\0") &&
        path.split(separator:"/",omittingEmptySubsequences:false).allSatisfy{!$0.isEmpty && $0 != "." && $0 != ".."}
    }
    static func checkState(_ state:LibraryState,root:URL)throws {
        let ids=Set(state.works.map(\.id))
        guard ids.count==state.works.count,Set(state.files.map(\.id)).count==state.files.count else{
            throw ImportError("ライブラリのIDが重複しています。")
        }
        for w in state.works {
            guard w.folders.allSatisfy(pathIsSafe) else{throw ImportError("フォルダ情報が無効です。")}
            try checkInside(root.appendingPathComponent(w.id.uuidString),root:root)
        }
        for f in state.files {
            guard ids.contains(f.workID),pathIsSafe(f.path),f.bytes>=0 else{throw ImportError("音声の保存先情報が無効です。")}
            try checkInside(root.appendingPathComponent(f.workID.uuidString).appendingPathComponent(f.path),root:root)
        }
    }
    static func checkInside(_ item:URL,root:URL)throws {
        let a=root.standardizedFileURL.resolvingSymlinksInPath().path
        let b=item.standardizedFileURL.resolvingSymlinksInPath().path
        guard b.hasPrefix(a+"/") else{throw ImportError("ライブラリ外への参照が含まれています。")}
    }
    static func read(_ root:URL)throws -> LibraryState {
        guard hasMarker(root) else{throw ImportError("LOOP Dataフォルダを確認できません。")}
        let state=try JSONDecoder().decode(LibraryState.self,from:Data(contentsOf:root.appendingPathComponent("library.json")))
        try checkState(state,root:root)
        return state
    }
    static func target(_ selection:URL)->(URL,Bool) {
        hasMarker(selection) ? (selection,false):(selection.appendingPathComponent(childName,isDirectory:true),true)
    }
    static func copyLibrary(source:URL,to target:URL,state:LibraryState,
                            control:ImportControl)throws {
        guard !fm.fileExists(atPath:target.path) else{throw ImportError("保存先に同じ名前のフォルダがあります。上書きはしません。")}
        let a=source.standardizedFileURL.resolvingSymlinksInPath().path
        let b=target.standardizedFileURL.resolvingSymlinksInPath().path
        guard a != b,!b.hasPrefix(a+"/"),!a.hasPrefix(b+"/") else{
            throw ImportError("現在のライブラリとは別のフォルダを選択してください。")
        }
        try checkState(state,root:source)
        let stage=target.deletingLastPathComponent().appendingPathComponent(".loop-migration-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:stage,withIntermediateDirectories:false)
        do {
            let total=max(1,state.works.count)
            for (i,w) in state.works.enumerated(){
                try control.check()
                control.update(0.8*Double(i)/Double(total),"作品をコピー・照合中 "+String(i+1)+"/"+String(total))
                let name=w.id.uuidString
                let original=source.appendingPathComponent(name,isDirectory:true)
                let copied=stage.appendingPathComponent(name,isDirectory:true)
                let files=state.files.filter{$0.workID==w.id}
                // Every registered file must exist and have the same digest.
                // Never commit a partial or incorrect library.
                if fm.fileExists(atPath:original.path){
                    try Importer.verifyStoredFiles(original,files:files)
                    try Importer.copyTree(original,copied,control)
                }else if files.isEmpty{
                    try fm.createDirectory(at:copied,withIntermediateDirectories:false)
                }else{throw ImportError("元の作品フォルダが見つかりません: "+w.title)}
                try Importer.verifyStoredFiles(copied,files:files)
                for f in files {
                    let u=copied.appendingPathComponent(f.path)
                    let digest=try Importer.digest(u,control:control)
                    guard digest==f.digest else{
                        throw ImportError("ファイルの照合に失敗: "+f.name)
                    }
                }
            }
            try control.check()
            control.update(0.85,"文字起こしとプレイリストを保存中")
            let transcript=source.appendingPathComponent(".transcripts",isDirectory:true)
            if fm.fileExists(atPath:transcript.path){
                let destination=stage.appendingPathComponent(".transcripts",isDirectory:true)
                try Importer.copyTree(transcript,destination,control)
                let a=try Importer.scanTree(transcript,control:control)
                let z=try Importer.scanTree(destination,control:control)
                let index=Dictionary(uniqueKeysWithValues:z.map{($0.path,$0)})
                guard a.count==z.count else{throw ImportError("文字起こしフォルダの照合に失敗しました。")}
                for item in a {
                    guard let copy=index[item.path],copy.isDirectory==item.isDirectory,copy.bytes==item.bytes else{
                        throw ImportError("文字起こしファイルの照合に失敗しました。")
                    }
                    if !item.isDirectory {
                        let originalDigest=try Importer.digest(item.url,control:control)
                        let copyDigest=try Importer.digest(copy.url,control:control)
                        guard originalDigest==copyDigest else{
                            throw ImportError("文字起こしファイルが一致しません。")
                        }
                    }
                }
            }
            let data=try JSONEncoder().encode(state)
            try data.write(to:stage.appendingPathComponent("library.json"),options:.atomic)
            try marker.write(to:stage.appendingPathComponent(markerName),options:.atomic)
            _=try read(stage)
            try control.check()
            guard !fm.fileExists(atPath:target.path) else{throw ImportError("保存先が使用されています。")}
            try fm.moveItem(at:stage,to:target)
            // The source remains untouched even after successful copy.
            _=try read(target)
            control.update(1,"移行完了")
        }catch{
            try? fm.removeItem(at:stage)
            throw error
        }
    }
}


// MARK: - Playback-only, on-device speech transcription for authorized streams
// Only use the public decoded-audio playback tap. No additional media fetch,
// original audio archive, microphone, or protected-content processing.
struct StreamTranscriptRecord: Codable, Identifiable {
    var schema_version = 1
    var id: String
    var source = "dlsite_play"
    var work_id: String
    var work_title: String
    var file_name: String
    var relative_path: String
    var revision: String
    var language = "ja-JP"
    var duration_seconds: Double?
    var recognized_from_seconds: Double
    var recognized_through_seconds: Double
    var complete: Bool
    var created_at: String
    var segments: [TranscriptSegment]
    var recognition_mode:String?=nil
    var source_channels:Int?=nil
}
struct StreamTranscriptTarget: Sendable {
    let id:String
    let workID:String
    let workTitle:String
    let path:String
    let name:String
    let revision:String
    let separateChannels:Bool
    init(workID:String,workTitle:String,path:String,name:String,revision:String,asset:String,separateChannels:Bool=false){
        self.workID=workID;self.workTitle=workTitle;self.path=path;self.name=name;self.revision=revision
        self.separateChannels=separateChannels
        let parts=[workID,revision,path,asset]+(separateChannels ? ["channel-split-v1"]:[])
        self.id=SHA256.hash(data:Data(parts.joined(separator:"\u{0}").utf8)).map{String(format:"%02x",$0)}.joined()
    }
}
private struct StreamTranscriptOutput: Sendable {
    let start:Double
    let end:Double
    let continuous:Bool
    let segments:[TranscriptSegment]
    let mode:String
    let sourceChannels:Int?
    init(start:Double,end:Double,continuous:Bool,segments:[TranscriptSegment],mode:String="mixed",sourceChannels:Int?=nil){
        self.start=start;self.end=end;self.continuous=continuous;self.segments=segments
        self.mode=mode;self.sourceChannels=sourceChannels
    }
}
private struct StreamPCM: @unchecked Sendable {
    let buffer:AVAudioPCMBuffer
    let start:Double
}
private final class StreamPCMFeed: @unchecked Sendable {
    let packets:AsyncStream<StreamPCM>
    private let continuation:AsyncStream<StreamPCM>.Continuation
    private let closureLock=NSLock()
    private var closed=false
    // Only the tap's serialized prepare/process/unprepare callbacks touch this.
    var format:AVAudioFormat?
    init(){
        let pair=AsyncStream<StreamPCM>.makeStream(bufferingPolicy:.bufferingOldest(120))
        packets=pair.stream;continuation=pair.continuation
    }
    func finish(){
        closureLock.lock();closed=true;closureLock.unlock()
        continuation.finish()
    }
    func receive(_ list:UnsafeMutablePointer<AudioBufferList>,frames:CMItemCount,start:Double){
        // Never wait for the UI's finish operation from the playback callback.
        guard closureLock.try() else{return}
        let shouldCopy = !closed
        closureLock.unlock()
        guard shouldCopy,let format,frames>0,frames<=65536,start.isFinite,start>=(-0.05),
              let copy=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(frames)) else{return}
        copy.frameLength=AVAudioFrameCount(frames)
        let src=UnsafeMutableAudioBufferListPointer(list)
        let dst=UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        guard src.count==dst.count else{return}
        for i in 0..<src.count {
            guard let a=src[i].mData,let b=dst[i].mData,
                  src[i].mDataByteSize>=dst[i].mDataByteSize else{return}
            memcpy(b,a,Int(dst[i].mDataByteSize))
        }
        // Bounded queue, never write audio bytes to disk; a gap is detected
        // from the source timecode rather than silently shifting timestamps.
        _ = push(StreamPCM(buffer:copy,start:max(0,start)))
    }
    // A playback buffer is read-only after copying; each channel has its own
    // converter and a bounded consumer queue.
    func push(_ packet:StreamPCM)->Bool{
        switch continuation.yield(packet){
        case .enqueued:return true
        case .dropped:
            continuation.finish()
            if closureLock.try(){closed=true;closureLock.unlock()}
            return false
        case .terminated:return false
        @unknown default:return false
        }
    }
}

#if compiler(>=6.2) && canImport(Speech)
@available(iOS 26.0, *)
private enum StreamSpeechEngine {
    static func installTap(item:AVPlayerItem,track:AVAssetTrack,feed:StreamPCMFeed)throws{
        var callbacks=MTAudioProcessingTapCallbacks(
            version:kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo:Unmanaged.passUnretained(feed).toOpaque(),
            init:{_,clientInfo,storage in
                storage.pointee=clientInfo
                if let clientInfo{_ = Unmanaged<StreamPCMFeed>.fromOpaque(clientInfo).retain()}
            },
            finalize:{tap in
                Unmanaged<StreamPCMFeed>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare:{tap,_,description in
                let feed=Unmanaged<StreamPCMFeed>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                var format=description.pointee
                feed.format=AVAudioFormat(streamDescription:&format)
            },
            unprepare:{tap in
                let feed=Unmanaged<StreamPCMFeed>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                feed.format=nil
            },
            process:{tap,frames,_,list,outFrames,outFlags in
                var time=CMTimeRange.invalid
                let status=MTAudioProcessingTapGetSourceAudio(tap,frames,list,outFlags,&time,outFrames)
                guard status==noErr,outFrames.pointee>0 else{return}
                let feed=Unmanaged<StreamPCMFeed>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                // The original buffers remain unchanged, so playback continues normally.
                feed.receive(list,frames:outFrames.pointee,start:time.start.seconds)
            })
        var tap:MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault,&callbacks,kMTAudioProcessingTapCreationFlag_PostEffects,&tap)==noErr,
              let tap else{throw ImportError("音声の再生タップを準備できません。")}
        let parameters=AVMutableAudioMixInputParameters(track:track)
        parameters.audioTapProcessor=tap
        let mix=AVMutableAudioMix()
        mix.inputParameters=[parameters]
        item.audioMix=mix
    }
    static func prepare()async throws->(SpeechTranscriber,AVAudioFormat){
        guard SpeechTranscriber.isAvailable,
              let locale=await SpeechTranscriber.supportedLocale(equivalentTo:Locale(identifier:"ja_JP")) else{
            throw ImportError("日本語の端末内文字起こしに対応していません。")
        }
        let transcriber=SpeechTranscriber(locale:locale,transcriptionOptions:[],reportingOptions:[],attributeOptions:[.audioTimeRange])
        if let request=try await AssetInventory.assetInstallationRequest(supporting:[transcriber]){
            try await request.downloadAndInstall()
        }
        guard let format=await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[transcriber]) else{
            throw ImportError("音声認識形式を準備できません。")
        }
        return(transcriber,format)
    }
    static func analyze(feed:StreamPCMFeed,transcriber:SpeechTranscriber,format:AVAudioFormat,
                        channelIndex:Int?=nil,channelLabel:String?=nil,expectedChannels:Int?=nil,
                        report:@escaping @Sendable (Double)->Void)async throws->StreamTranscriptOutput{
        let analyzer=SpeechAnalyzer(modules:[transcriber])
        // Unbounded analysis input is safe here only for the bounded real-time
        // producer: use a second bounded queue to ensure memory cannot grow.
        let pair=AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy:.bufferingOldest(120))
        let converterTask=Task.detached(priority:.utility){() -> (Double,Double,Bool) in
            defer{pair.continuation.finish()}
            var first:Double?,end:Double=0,continuous=true
            var converter:AVAudioConverter?
            var previousFormat:AVAudioFormat?
            let isolated=channelIndex.map{SelectedChannelConverter(index:$0,target:format)}
            var lastReport:Double = -5
            for await packet in feed.packets {
                if Task.isCancelled{continuous=false;break}
                let input=packet.buffer
                if let expectedChannels,Int(input.format.channelCount) != expectedChannels{continuous=false;break}
                let interval=Double(input.frameLength)/input.format.sampleRate
                guard interval.isFinite,interval>0,packet.start.isFinite else{continuous=false;break}
                // A seek, dropped packet, or discontinuity ends this run.
                if first != nil && abs(packet.start-end)>0.20{continuous=false;break}
                if first==nil{first=packet.start}
                let output:AVAudioPCMBuffer
                if let isolated{
                    guard let converted=try? isolated.convert(input) else{continuous=false;break}
                    if converted.frameLength==0{end=packet.start+interval;continue}
                    output=converted
                }else if input.format==format{output=input}
                else{
                    if previousFormat != input.format{
                        converter=AVAudioConverter(from:input.format,to:format)
                        converter?.primeMethod = .none
                        previousFormat=input.format
                    }
                    guard let converter,
                          let converted=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(ceil(Double(input.frameLength)*format.sampleRate/input.format.sampleRate)+1024)) else{continuous=false;break}
                    var supplied=false
                    var error:NSError?
                    let result=converter.convert(to:converted,error:&error){_,status in
                        if supplied{status.pointee = .noDataNow;return nil}
                        supplied=true;status.pointee = .haveData;return input
                    }
                    guard result != .error,error==nil else{continuous=false;break}
                    if converted.frameLength==0{end=packet.start+interval;continue}
                    output=converted
                }
                // Analysis timestamps start at zero for this continuous run.
                // The first actual media time is added only when writing JSON.
                if case .dropped = pair.continuation.yield(AnalyzerInput(buffer:output)){continuous=false;break}
                end=packet.start+interval
                if end-lastReport>=2{report(end);lastReport=end}
            }
            feed.finish()
            return(first ?? 0,end,continuous)
        }
        return try await withTaskCancellationHandler(operation:{
            async let resultSegments=collect(transcriber)
            do{
                let last=try await analyzer.analyzeSequence(pair.stream)
                let coverage=await converterTask.value
                guard let last,coverage.1>coverage.0 else{throw ImportError("再生音声を受け取れませんでした。このストリームでは文字起こしできない可能性があります。")}
                try await analyzer.finalizeAndFinish(through:last)
                let segments=try await resultSegments
                let absolute=segments.compactMap{segment -> TranscriptSegment? in
                    let start=max(coverage.0,segment.start+coverage.0)
                    let end=min(coverage.1,segment.end+coverage.0)
                    guard end>start else{return nil}
                    return TranscriptSegment(start:start,end:end,text:segment.text,channel:channelLabel)
                }
                return StreamTranscriptOutput(start:coverage.0,end:coverage.1,continuous:coverage.2,segments:absolute,
                    mode:channelLabel=="mono" ? "mono":(channelLabel==nil ? "mixed":"separate_stereo"),sourceChannels:expectedChannels)
            }catch{
                feed.finish();converterTask.cancel();pair.continuation.finish()
                await analyzer.cancelAndFinishNow()
                throw error
            }
        },onCancel:{
            feed.finish();converterTask.cancel();pair.continuation.finish()
            Task{await analyzer.cancelAndFinishNow()}
        })
    }
    // One playback tap, two independent SpeechAnalyzer sessions, no secondary
    // media request and no persisted decoded audio. If either lane cannot keep
    // up, stop capture rather than inventing or shifting the other lane's time.
    static func analyzeStereo(feed:StreamPCMFeed,left:(SpeechTranscriber,AVAudioFormat),
                              right:(SpeechTranscriber,AVAudioFormat),
                              report:@escaping @Sendable (Double)->Void)async throws->StreamTranscriptOutput{
        let l=StreamPCMFeed(),r=StreamPCMFeed()
        let distributor=Task.detached(priority:.utility){
            defer{l.finish();r.finish();feed.finish()}
            for await packet in feed.packets{
                if Task.isCancelled || !l.push(packet) || !r.push(packet){break}
            }
        }
        return try await withTaskCancellationHandler(operation:{
            async let a=analyze(feed:l,transcriber:left.0,format:left.1,channelIndex:0,channelLabel:"left",expectedChannels:2,report:report)
            async let b=analyze(feed:r,transcriber:right.0,format:right.1,channelIndex:1,channelLabel:"right",expectedChannels:2,report:{_ in})
            do{
                let (lo,ro)=try await (a,b)
                _ = await distributor.value
                let start=max(lo.start,ro.start),end=min(lo.end,ro.end)
                guard end>start else{throw ImportError("左右両方の音声を取得できませんでした。")}
                let segments=(lo.segments+ro.segments).compactMap{seg -> TranscriptSegment? in
                    // Keep only segments wholly contained in the shared observed interval.
                    guard seg.start>=start-0.001,seg.end<=end+0.001 else{return nil}
                    return seg
                }.sorted{a,b in a.start==b.start ? (a.channel ?? "")<(b.channel ?? "") : a.start<b.start}
                return StreamTranscriptOutput(start:start,end:end,continuous:lo.continuous && ro.continuous,
                    segments:segments,mode:"separate_stereo",sourceChannels:2)
            }catch{
                feed.finish();l.finish();r.finish();distributor.cancel();throw error
            }
        },onCancel:{
            feed.finish();l.finish();r.finish();distributor.cancel()
        })
    }
    private static func collect(_ transcriber:SpeechTranscriber)async throws->[TranscriptSegment]{
        var segments=[TranscriptSegment]()
        for try await result in transcriber.results{
            try Task.checkCancellation()
            guard result.isFinal else{continue}
            let text=String(result.text.characters).trimmingCharacters(in:.whitespacesAndNewlines)
            let start=result.range.start.seconds,end=CMTimeRangeGetEnd(result.range).seconds
            if !text.isEmpty,start.isFinite,end.isFinite,end>start{
                segments.append(TranscriptSegment(start:start,end:end,text:text))
            }
        }
        return segments.sorted{$0.start<$1.start}
    }
}
#endif

@MainActor final class StreamTranscriptManager:ObservableObject{
    @Published private(set) var automatic=UserDefaults.standard.bool(forKey:"loop.transcription.dlsite.auto")
    @Published private(set) var separateChannels=UserDefaults.standard.object(forKey:"loop.transcription.dlsite.separate") as? Bool ?? true
    @Published private(set) var records:[String:StreamTranscriptRecord]=[:]
    @Published private(set) var status=""
    @Published private(set) var activeID:String?
    @Published private(set) var finalizing=0
    @Published private(set) var storageError:String?
    private var directory:URL?
    private var generation=UUID()
    private var capture:StreamPCMFeed?
    private var worker:Task<StreamTranscriptOutput,Error>?
    private var activeTarget:StreamTranscriptTarget?
    var available:Bool{TranscriptEngine.available && directory != nil && storageError==nil}
    var busy:Bool{activeID != nil || finalizing>0}
    var selectedRecords:[StreamTranscriptRecord]{
        records.values.filter{record in
            separateChannels ? (record.recognition_mode=="separate_stereo" || record.recognition_mode=="mono") :
                (record.recognition_mode==nil || record.recognition_mode=="mixed")
        }
    }
    func configure(root:URL){
        let dir=root.appendingPathComponent(".transcripts/dlsite",isDirectory:true)
        do{
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            try IndependentLibrary.checkInside(dir,root:root)
            directory=dir
            if let data=try? Data(contentsOf:dir.appendingPathComponent("channel-mode.json")),
               let value=try? JSONDecoder().decode(Bool.self,from:data){separateChannels=value}
            let entries=try FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil)
            for url in entries where url.pathExtension=="json" {
                if let data=try? Data(contentsOf:url),let record=try? JSONDecoder().decode(StreamTranscriptRecord.self,from:data),
                   record.id==url.deletingPathExtension().lastPathComponent,
                   record.id.range(of:#"^[0-9a-f]{64}$"#,options:.regularExpression) != nil{
                    records[record.id]=record
                }
            }
        }catch{storageError="DLsite文字起こしの保存先を開けません。"}
    }
    func setAutomatic(_ enabled:Bool){
        automatic=enabled;UserDefaults.standard.set(enabled,forKey:"loop.transcription.dlsite.auto")
        if !enabled{finish(natural:false,duration:0)}
    }
    func setSeparateChannels(_ value:Bool){
        guard !busy else{return}
        separateChannels=value;UserDefaults.standard.set(value,forKey:"loop.transcription.dlsite.separate")
        if let directory{
            do{try JSONEncoder().encode(value).write(to:directory.appendingPathComponent("channel-mode.json"),options:.atomic)}
            catch{storageError="DLsiteの認識方式を保存できません。"}
        }
    }
    func prepare(item:AVPlayerItem,target:StreamTranscriptTarget)async{
        guard automatic,available,records[target.id]?.complete != true else{return}
        finish(natural:false,duration:0)
        let token=UUID();generation=token;activeID=target.id;status="文字起こしの準備中"
        #if compiler(>=6.2) && canImport(Speech)
        if #available(iOS 26.0, *){
            do{
                guard try await item.asset.load(.hasProtectedContent)==false else{throw ImportError("保護された音声は文字起こしできません。")}
                let tracks=try await item.asset.loadTracks(withMediaType:.audio)
                guard let track=tracks.first else{throw ImportError("再生音声トラックを確認できません。")}
                var channels:Int?=nil
                if target.separateChannels{
                    let descriptions=try await track.load(.formatDescriptions)
                    let found=Set<Int>(descriptions.compactMap{description in
                        CMAudioFormatDescriptionGetStreamBasicDescription(description).map{Int($0.pointee.mChannelsPerFrame)}
                    })
                    guard found.count==1,let count=found.first,(count==1 || count==2) else{
                        throw ImportError("左右個別認識に必要なチャンネル情報を確認できません。通常認識をお試しください。")
                    }
                    channels=count
                }
                let primary=try await StreamSpeechEngine.prepare()
                let secondary:(SpeechTranscriber,AVAudioFormat)?
                if channels==2{secondary=try await StreamSpeechEngine.prepare()}else{secondary=nil}
                guard generation==token,automatic,!Task.isCancelled else{return}
                let feed=StreamPCMFeed()
                try StreamSpeechEngine.installTap(item:item,track:track,feed:feed)
                capture=feed;activeTarget=target
                let isStereo=channels==2
                let sourceChannels=channels
                status=isStereo ? "左右個別文字起こし中":"再生音声の文字起こし中"
                worker=Task.detached(priority:.utility){[weak self] in
                    let report:@Sendable (Double)->Void={time in
                        Task{@MainActor [weak self] in
                            guard let self,self.generation==token else{return}
                            self.status=(isStereo ? "左右個別認識中 · ":"文字起こし中 · ")+durationText(time)
                        }
                    }
                    if let secondary{return try await StreamSpeechEngine.analyzeStereo(feed:feed,left:primary,right:secondary,report:report)}
                    return try await StreamSpeechEngine.analyze(feed:feed,transcriber:primary.0,format:primary.1,
                        channelIndex:sourceChannels==1 ? 0:nil,channelLabel:sourceChannels==1 ? "mono":nil,
                        expectedChannels:sourceChannels,report:report)
                }
                return
            }catch{
                if generation==token{activeID=nil;status="文字起こしできません。形式・認識モデル・端末の対応状況を確認してください。"}
                return
            }
        }
        #endif
        activeID=nil;status="iOS 26対応ビルドが必要です。"
    }
    func finish(natural:Bool,duration:Double){
        generation=UUID()
        let previous=capture,task=worker,target=activeTarget
        let wasPreparing=activeID != nil && task == nil
        capture=nil;worker=nil;activeTarget=nil;activeID=nil
        previous?.finish()
        guard let task,let target else{
            if wasPreparing{status="文字起こしの準備を中止しました"}
            return
        }
        status="文字起こしを保存中";finalizing+=1
        Task{@MainActor [weak self] in
            guard let self else{return}
            defer{self.finalizing=max(0,self.finalizing-1)}
            do{
                let output=try await task.value
                let durationKnown=duration.isFinite && duration>0
                let total=durationKnown ? duration:max(output.end,0)
                let complete=natural && durationKnown && output.continuous && output.start<0.3 && output.end>=total-0.75
                var rec=StreamTranscriptRecord(id:target.id,work_id:target.workID,work_title:target.workTitle,file_name:target.name,
                    relative_path:target.path,revision:target.revision,duration_seconds:durationKnown ? total:nil,
                    recognized_from_seconds:output.start,recognized_through_seconds:output.end,complete:complete,
                    created_at:ISO8601DateFormatter().string(from:Date()),segments:output.segments)
                rec.schema_version=2;rec.recognition_mode=output.mode;rec.source_channels=output.sourceChannels
                // Preserve a complete record or a longer partial run on replay.
                let old=self.records[rec.id]
                if old?.complete != true && (complete || (old?.recognized_through_seconds ?? 0)-(old?.recognized_from_seconds ?? 0)<=output.end-output.start){
                    guard let dir=self.directory else{throw ImportError("保存先がありません。")}
                    let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
                    try encoder.encode(rec).write(to:dir.appendingPathComponent(rec.id+".json"),options:.atomic)
                    self.records[rec.id]=rec
                }
                if self.activeID==nil{self.status=complete ? "文字起こし完了":"途中まで保存しました"}
            }catch{
                if self.activeID==nil{self.status="文字起こしを保存できませんでした。再生形式または音声認識の対応状況を確認してください。"}
            }
        }
    }
    func export(workID:String?=nil)throws->TranscriptExportBatch{
        let files=selectedRecords.filter{workID==nil || $0.work_id==workID}.sorted{$0.relative_path<$1.relative_path}
        guard !files.isEmpty else{throw ImportError("書き出せる文字起こし結果がありません。")}
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("LOOP-DLsite-JSON-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var urls=[URL]()
        let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        do{
            for record in files{
                var name=""
                for c in record.file_name{
                    if (name+String(c)).utf8.count>120{break}
                    if c != "/" && c != "\\" && c != "\0"{name.append(c)}
                }
                let mode=record.recognition_mode=="separate_stereo" ? "-stereo":(record.recognition_mode=="mono" ? "-mono":"")
                let url=folder.appendingPathComponent(record.work_id+"-"+name+mode+"-"+String(record.id.prefix(12))+".json")
                try encoder.encode(record).write(to:url,options:.atomic);urls.append(url)
            }
            return TranscriptExportBatch(folder:folder,files:urls)
        }catch{try? FileManager.default.removeItem(at:folder);throw error}
    }
}

import Foundation
@main struct QueueTests {
    static func main() {
        let a=UUID(), b=UUID(), c=UUID()
        var q=PlaybackQueue()
        q.replace([b,a,b]); assert(q.entries.map(\.trackID)==[b,a,b])
        assert(Set(q.entries.map(\.id)).count==3)
        assert(q.next(automatic:true)?.trackID==a)
        q.add([c], next:true); assert(q.entries.map(\.trackID)==[b,a,c,b])
        q.repeatMode = .one; assert(q.next(automatic:true)?.trackID==a)
        assert(q.next(automatic:false)?.trackID==c)
        q.repeatMode = .off; assert(q.next(automatic:true)?.trackID==b)
        assert(q.next(automatic:true)==nil)
        q.repeatMode = .all; assert(q.next(automatic:true)?.trackID==b)
        q.replace([a,b,c]); q.shuffle=true; q.repeatMode = .off
        var played=Set([q.currentID!])
        for _ in 0..<2 { played.insert(q.next(automatic:true)!.id) }
        assert(played.count==3); assert(q.next(automatic:true)==nil)
        print("Queue logic passed")
    }
}

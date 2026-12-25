import AppKit

@main
@MainActor
enum Bench {
    static var sink = 0
    static func clock() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
    @inline(never)
    static func observe(_ apps: [TargetApp]) -> Int {
        apps.count &+ (apps.first?.name.utf8.count ?? 0) &+ (apps.last?.name.utf8.count ?? 0)
    }
    static func time(_ label: String, _ samples: Int, count: Int = 1, _ f: (Int) -> Int) {
        var values: [Double] = []
        var cpu: [Double] = []
        for i in 0..<samples {
            autoreleasepool {
                let startCPU = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                let start = clock()
                var n = 0
                for j in 0..<count { n &+= f(i*count+j) }
                let end = clock()
                cpu.append(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - startCPU) / Double(count) / 1000)
                values.append(Double(end - start) / Double(count) / 1000)
                sink &+= n
            }
        }
        values.sort()
        cpu.sort()
        let mean = values.reduce(0,+) / Double(samples)
        let p50 = values[(samples-1)/2]
        let p95 = values[Int(ceil(Double(samples)*0.95))-1]
        print(label, "n=\(samples*count)", String(format: "mean_us=%.3f median_us=%.3f p95_us=%.3f cpu_median_us=%.3f", mean, p50, p95, cpu[(samples-1)/2]))
    }
    static func main() async throws {
        setbuf(stdout, nil)
        let start = clock()
        let prefs = UserDefaults(suiteName: "local.spire.vail.ephemeral.\(UUID().uuidString)")!
        let store = AppStore(defaults: prefs)
        while store.loading || store.applications.isEmpty {
            if clock() - start > 15_000_000_000 { throw VailError("No catalog after 15 s") }
            try await Task.sleep(for: .milliseconds(1))
        }
        print("initial_catalog_us=\((clock()-start)/1000) rows=\(store.applications.count) running=\(store.running.count)")
        let apps = store.applications
        let terms = ["微","微信","微信输入法","WeType","微信键盘","输入法","微信输入","Chrome","com.apple","a","Vail-no-match",""]
        let digest = terms.map { q in store.query = q; return store.visible.count }
        print("query_count_signature", digest)
        let raw = apps.enumerated().sorted { a, b in
            // Stable shuffled order for identical sort inputs across processes.
            UInt64(a.offset) &* 11400714819323198485 < UInt64(b.offset) &* 11400714819323198485
        }.map(\.element)
        time("discover_warm", 5) { _ in TargetApp.discover(extras: []).count }
        time("alphabetical_sort_reference", 25) { _ in
            observe(raw.sorted { a,b in
                let c = a.name.localizedStandardCompare(b.name)
                return c == .orderedSame ? a.id < b.id : c == .orderedAscending
            })
        }
        time("updateRunning_unchanged", 30) { _ in
            store.updateRunning()
            return store.applications.count
        }
        time("scope_switch_and_visible", 60) { i in
            store.scope = i % 2 == 0 ? .running : .all
            return observe(store.visible)
        }
        time("query_change_and_visible", 72) { i in
            store.query = terms[i % terms.count]
            return observe(store.visible)
        }
        time("query_change_visible_plus_first", 60) { i in
            store.query = terms[i % terms.count]
            return observe(store.visible) + (store.visible.first?.name.utf8.count ?? 0)
        }
        for (key, q) in [("all",""),("wetype","微信输入法")] {
            store.query = q
            sink &+= observe(store.visible)
            time("visible_reread_" + key, 30, count: 4) { _ in observe(store.visible) }
        }
        print("checksum=\(sink)")
    }
}

// Read-only batch test: ReadOnlyProbe over the first 1000 programs of the test project.
//
// The module changes nothing and the spec is not `writable()`, so programs open read-only.
// Output is printed every 100 programs, which gives a background run steady progress lines.

val progs = programs("project_dir LIKE '%/blackbox_firmwares_test'").expect()
    .sortedBy { it.binaryId ?: Long.MAX_VALUE }
    .take(1000)
println("programs selected: ${progs.size}")

val spec = ModuleSpec("org.iotsplab.akiba.process.ReadOnlyProbe")
var ok = 0
var failed = 0
var totalFunctions = 0L
var totalBlocks = 0L
var totalBytes = 0L

for ((index, batch) in progs.chunked(100).withIndex()) {
    val runs = runAll(batch, spec).expect()
    runs.values.forEach { run ->
        if (run.statusName == "SUCCESS") {
            ok++
            totalFunctions += (run.result?.get("functions") as? Number)?.toLong() ?: 0L
            totalBlocks += (run.result?.get("blocks") as? Number)?.toLong() ?: 0L
            totalBytes += (run.result?.get("initialized_bytes") as? Number)?.toLong() ?: 0L
        } else {
            failed++
            println("  failed ${run.programId}: ${run.statusName} ${run.result}")
        }
    }
    val done = minOf((index + 1) * 100, progs.size)
    println("progress: $done / ${progs.size} — ok=$ok failed=$failed")
}

println(
    "done: ${progs.size} programs, ok=$ok failed=$failed, " +
        "functions=$totalFunctions blocks=$totalBlocks initialized_bytes=$totalBytes"
)

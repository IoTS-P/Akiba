// Runs Ghidra auto analysis over programs of a project.
//
// AutoAnalyzer only analyzes programs that are not marked analyzed yet, so this script can be
// repeated after adding new files: finished programs are skipped without being opened for
// writing. Pass mapOf("ignoreAnalyzedFlag" to true) to re-analyze everything, or
// mapOf("checkOnly" to true) to just report the marker without changing anything.
//
// The module declares no result table; the program is saved by the plan runtime when the
// analysis changed it.

val progs = programs("project_dir LIKE '%/blackbox_firmwares_test'")
    .expect()
    .sortedBy { it.binaryId ?: Long.MAX_VALUE }

val total = progs.size
println("programs selected: $total")
var ok = 0
var failed = 0
var done = 0

for (batch in progs.chunked(25)) {
    val runs = runAll(batch, ModuleSpec("org.iotsplab.akiba.process.AutoAnalyzer").writable()).expect()
    runs.values.forEach { run ->
        if (run.isSuccess) ok++ else failed++
        done++
    }
    println("progress: $done / $total — ok=$ok failed=$failed")
}
println("done: $total programs, ok=$ok failed=$failed")

// Trims zero runs out of every program already in the blackbox_firmwares_all project.
//
// The trim half of plan-blackbox-import-trim.kts on its own: run it to finish the pass
// after an interruption. A program nothing changed in is not re-saved, so a second pass
// over programs already trimmed costs only the scan.

val programs = programs("project_dir LIKE '%/blackbox_firmwares_all'").expect()
println("programs indexed: ${programs.size}")

val runs = runAll(programs, ModuleSpec("org.iotsplab.akiba.process.ZeroTrimmer").writable()).expect()
val failed = runs.filterValues { it.statusName != "SUCCESS" }
println("trimmed: ${runs.size - failed.size}/${runs.size}, failed: ${failed.size}")
failed.entries.take(10).forEach { (id, run) ->
    println("  failed $id: ${run.statusName} ${run.result}")
}

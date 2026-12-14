// One Ghidra project from the whole firmware corpus, then trim long zero runs out of every
// program.
//
// Run inside the container:
//   cd /home/akiba/akiba_framework
//   bin/akiba -c /tmp/plan-config.json --db-password "$(cat ~/.akiba/db_password)" \
//     -p examples/plan-blackbox-import-trim.kts
//
// `createPrograms` is the slow half (reading 50 GB into Ghidra), `runAll` with `writable()`
// reopens each program for editing and saves it after ZeroTrimmer returns a success.

// createOrOpen + the skipping import make this resumable: run it again after an interruption
// and the programs already in the project are counted, not rebuilt.
val project = createOrOpenProject("blackbox_firmwares_all").expect()
val all = binaries().expect()
println("binaries registered: ${all.size}")

val created = createPrograms(all, project).expect()
println("programs in project: $created")

val programs = programs("project_dir LIKE '%/blackbox_firmwares_all'").expect()
println("programs indexed: ${programs.size}")

val runs = runAll(programs, ModuleSpec("org.iotsplab.akiba.process.ZeroTrimmer").writable()).expect()
val failed = runs.filterValues { it.statusName != "SUCCESS" }
println("trimmed: ${runs.size - failed.size}/${runs.size}, failed: ${failed.size}")
failed.entries.take(10).forEach { (id, run) ->
    println("  failed $id: ${run.statusName} ${run.result}")
}

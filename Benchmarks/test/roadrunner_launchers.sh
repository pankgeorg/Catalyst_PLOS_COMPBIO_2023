#!/bin/bash
set -eu

benchmarks=$(cd "${1:-"$(dirname "$0")/.."}" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

cat > "$scratch/record-call" <<'STUB'
#!/bin/bash
status=0
if [ ! -s "$CALLS" ]; then
    status=$FIRST_EXIT
fi
printf '%s\n' "$*" >> "$CALLS"
exit "$status"
STUB
chmod +x "$scratch/record-call"
ln -s record-call "$scratch/julia"
ln -s record-call "$scratch/sbatch"

failed=0
check_launcher() {
    local script=$1 first_exit=$2 expected_calls=$3
    local status=0 calls
    : > "$scratch/calls"
    (
        cd "$benchmarks/RoadRunner"
        PATH="$scratch:$PATH" CALLS="$scratch/calls" FIRST_EXIT="$first_exit" bash "$script"
    ) > "$scratch/launcher.log" 2>&1 || status=$?
    calls=$(wc -l < "$scratch/calls")
    printf '%s with first exit %s -> status %s, calls %s (expected %s, %s)\n' \
        "$script" "$first_exit" "$status" "$calls" "$first_exit" "$expected_calls"
    if [ "$status" -ne "$first_exit" ] || [ "$calls" -ne "$expected_calls" ]; then
        failed=1
    fi
}

check_launcher run_hpc_jobs.sh 42 1
check_launcher run_hpc_jobs.sh 0 6
for script in run_benchmarks_roadrunner_{ode,ode_steady_state,ssa}.sh; do
    check_launcher "$script" 17 1
    check_launcher "$script" 0 3
done

rr_log=$(awk '$1 == "#SBATCH" && $2 == "-o" {print $3}' "$benchmarks/RoadRunner/run_benchmarks_roadrunner_ssa.sh")
copasi_log=$(awk '$1 == "#SBATCH" && $2 == "-o" {print $3}' "$benchmarks/COPASI/run_benchmarks_copasi_ssa.sh")
printf 'SSA logs %s and %s\n' "$rr_log" "$copasi_log"
if [ -z "$rr_log" ] || [ -z "$copasi_log" ] || [ "$rr_log" = "$copasi_log" ]; then
    failed=1
fi
exit "$failed"

"""Usage: tests/run.sh [name filter]. Runs the tests in parallel."""
import os, sys, time, traceback
from concurrent.futures import ProcessPoolExecutor, as_completed
import test_updates
from harness import EmulatorCrash

def run(name):
    started, crashes = time.time(), 0
    while True:
        try: getattr(test_updates, name)()
        except EmulatorCrash:
            # CraftOS-PC sometimes segfaults. Failed checks are never repeated.
            crashes += 1
            if crashes < 3: continue
            return name, time.time() - started, crashes, traceback.format_exc(limit=-3)
        except BaseException: return name, time.time() - started, crashes, traceback.format_exc(limit=-3)
        return name, time.time() - started, crashes, None

if __name__ == "__main__":
    names = [n for n in dir(test_updates) if n.startswith("test_") and (len(sys.argv) < 2 or sys.argv[1] in n)]
    failed = 0
    # Tests mostly wait for timers, so far more of them than cores can run at once.
    with ProcessPoolExecutor(int(os.environ.get("JOBS", 4 * (os.cpu_count() or 2)))) as pool:
        for job in as_completed([pool.submit(run, n) for n in names]):
            name, seconds, crashes, error = job.result()
            print(f"{'FAIL' if error else 'ok  '} {name} ({seconds:.0f}s)" + (f", emulator crashed {crashes}x" if crashes else ""), flush=True)
            if error: failed += 1; print(error, flush=True)
    print(f"{len(names) - failed} of {len(names)} tests passed")
    sys.exit(bool(failed or not names))

"""Usage: tests/run.sh [name filter]. Runs the tests in parallel."""
import os, sys, time, traceback
from concurrent.futures import ProcessPoolExecutor, as_completed
import test_access, test_farms, test_network, test_pocket, test_servers, test_storage, test_updates
from harness import EmulatorCrash

TESTS = {name: test for module in (test_updates, test_network, test_farms, test_servers, test_storage, test_pocket, test_access)
         for name, test in vars(module).items() if name.startswith("test_")}

def run(name):
    started, crashes = time.time(), 0
    while True:
        try: TESTS[name]()
        except EmulatorCrash:
            # CraftOS-PC sometimes segfaults or locks up. Failed checks are never repeated.
            crashes += 1
            if crashes < 3: continue
            return name, time.time() - started, crashes, traceback.format_exc(limit=-3)
        except BaseException: return name, time.time() - started, crashes, traceback.format_exc(limit=-3)
        return name, time.time() - started, crashes, None

if __name__ == "__main__":
    names = [n for n, test in TESTS.items() if len(sys.argv) < 2 or sys.argv[1] in f"{test.__module__}.{n}"]
    failed = 0
    # Tests mostly wait for timers, so far more of them than cores can run at once.
    with ProcessPoolExecutor(int(os.environ.get("JOBS", 4 * (os.cpu_count() or 2)))) as pool:
        for job in as_completed([pool.submit(run, n) for n in names]):
            name, seconds, crashes, error = job.result()
            print(f"{'FAIL' if error else 'ok  '} {name} ({seconds:.0f}s)" + (f", emulator crashed {crashes}x" if crashes else ""), flush=True)
            if error: failed += 1; print(error, flush=True)
    print(f"{len(names) - failed} of {len(names)} tests passed")
    sys.exit(bool(failed or not names))

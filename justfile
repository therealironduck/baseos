# Lists all commands
default:
    @just --list --unsorted

# Runs the tests, or only those whose name contains the filter
test filter="":
    @tests/run.sh {{ filter }}

# Starts a fresh test bench in tmux: a server, a farm, a client and a pocket computer
run:
    @tests/with-craftos.sh python3 bench/bench.py start

# Opens the running test bench again
attach:
    @python3 -B bench/bench.py attach

# Stops the test bench
stop:
    @python3 -B bench/bench.py stop

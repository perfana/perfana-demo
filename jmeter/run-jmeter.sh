#!/bin/sh
# Run JMeter test plans matching the JMETER_TEST glob pattern.
# Called by perfana-cli as an onStartTest command event.
# Arguments: $1 = testRunId (from perfana-cli __testRunId__ substitution)

TEST_RUN_ID="$1"

# Load shape; override per demo with JMETER_THREADS / JMETER_RAMP_TIME / JMETER_DURATION (seconds).
THREADS="${JMETER_THREADS:-10}"
RAMP_TIME="${JMETER_RAMP_TIME:-60}"
DURATION="${JMETER_DURATION:-360}"

for f in /tests/src/test/jmeter/${JMETER_TEST}; do
  breaktest.sh -n -t "$f" \
    -JHOST=afterburner-fe \
    -JPORT=8080 \
    -JPROTOCOL=http \
    -JTHREADS="$THREADS" \
    -JRAMP_TIME="$RAMP_TIME" \
    -JDURATION="$DURATION" \
    -JrunId="$TEST_RUN_ID" \
    -Jtest.testRunId="$TEST_RUN_ID" \
    -JtimescaleHost=host.docker.internal \
    -JtimescalePassword=perfana \
    -j "/tests/target/jmeter-$(basename "$f" .jmx).log" \
    -l "/tests/target/results/$(basename "$f" .jmx).jtl" \
    -e -o "/tests/target/reports/$(basename "$f" .jmx)" &
done

wait

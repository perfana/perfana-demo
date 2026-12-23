#!/usr/bin/env bash
set -o pipefail
set -o nounset

if [ $# -ne 1 ]; then
  echo "Supply one option: 'baseline', 'cpu', 'backend', 'pool', 'backend-delay', 'stresstest', or 'custom'."
  exit 1
fi

# Function to restart afterburner services
COMPOSE_FILE="docker-compose.yml"

# perfana-cli config inside the jmetertest container, and the JMeter load shape (seconds).
# The backend-delay and stresstest options override these.
PERFANA_CONFIG="/tests/perfana.yaml"
JMETER_DURATION=360
JMETER_THREADS=10
JMETER_RAMP_TIME=60
# Only perfana-stresstest.yaml reads this; the other configs hold the key themselves.
PERFANA_API_KEY=""

restart_afterburner() {
    docker compose -f "$COMPOSE_FILE" stop afterburner-fe
    docker compose -f "$COMPOSE_FILE" stop afterburner-be
    docker compose -f "$COMPOSE_FILE" rm -f afterburner-fe
    docker compose -f "$COMPOSE_FILE" rm -f afterburner-be
    docker compose -f "$COMPOSE_FILE" up -d afterburner-fe
    docker compose -f "$COMPOSE_FILE" up -d afterburner-be
}

while (( "$#" )); do
  case "$1" in
    baseline)
      echo "Deploying and testing baseline (JMeter Webshop tests in parallel)."
      export SUT_VERSION=2.4.3-good-baseline
      export GIT_SHA=4e2db5f
      export ANNOTATIONS="Proxy Dev: make cpu more efficient"
      export JMETER_TEST="webshop-*.jmx"
      restart_afterburner
      break
    ;;
    backend)
      echo "Deploying and testing image with backend calls issue (JMeter Webshop tests in parallel)."
      export SUT_VERSION=2.4.3-increased-backend-calls
      export GIT_SHA=a2d09ca
      export ANNOTATIONS="Proxy Dev: Accidentally triple the amount of back end calls"
      export JMETER_TEST="webshop-*.jmx"
      restart_afterburner
      break
    ;;
    cpu)
      echo "Deploying and testing baseline with cpu issue (JMeter Webshop tests in parallel)."
      export SUT_VERSION=2.4.3-changed-matrix-calc
      export GIT_SHA=26361d2
      export ANNOTATIONS="Proxy Dev: make matrix calculation more variable"
      export JMETER_TEST="webshop-*.jmx"
      restart_afterburner
      break
    ;;
    pool)
      echo "Deploying and testing version with connection pool issue (JMeter Webshop tests in parallel)."
      export SUT_VERSION=2.4.3-default-http-conn-pool
      export GIT_SHA=19b60ef
      export ANNOTATIONS="Proxy Dev: use default httpclient connection pool size"
      export JMETER_TEST="webshop-*.jmx"
      restart_afterburner
      break
    ;;
    backend-delay)
      echo "Backend-delay demo: halfway through the run the supplier backends get slower (own workload, backendDelay)."
      echo "Compare the two halves in the Distributed Tracing card: Traces Diff > Two time ranges in this run."
      export SUT_VERSION=2.4.3-good-baseline
      export GIT_SHA=4e2db5f
      export ANNOTATIONS="Demo: supplier stock and pricing APIs slow down halfway through the run"
      export JMETER_TEST="backend-delay-demo.jmx"
      PERFANA_CONFIG="/tests/perfana-backend-delay.yaml"
      JMETER_DURATION=600
      # WireMock serves the supplier APIs that afterburner-be calls.
      docker compose -f "$COMPOSE_FILE" up -d wiremock
      restart_afterburner
      break
    ;;
    stresstest)
      echo "Stress test: traffic grows until the CPU alert fires and Perfana aborts the run (own workload, stresstest)."
      export SUT_VERSION=2.4.3-good-baseline
      export GIT_SHA=4e2db5f
      export ANNOTATIONS="Stress test: load grows until the CPU alert aborts the run"
      export JMETER_TEST="stresstest.jmx"
      PERFANA_CONFIG="/tests/perfana-stresstest.yaml"
      # Users, added evenly over the ramp-up.
      JMETER_THREADS="${STRESS_THREADS:-300}"
      JMETER_RAMP_TIME=840
      JMETER_DURATION=900
      PERFANA_API_KEY="$(sed -n 's/^ *apiKey: *"\(.*\)"/\1/p' jmeter/perfana.yaml | head -1)"
      ./scripts/configure-cpu-abort.sh "$PERFANA_API_KEY" || exit 1
      restart_afterburner
      break
    ;;
    custom)
      if [ -z "${SUT_VERSION:-}" ]; then
        echo "Error: SUT_VERSION must be set when using 'custom'." >&2
        echo "Example: SUT_VERSION=abc1234-jdk21 ./deploy-and-test-jmeter.sh custom" >&2
        exit 1
      fi
      echo "Deploying and testing custom build: ${SUT_VERSION}"
      export GIT_SHA="${GIT_SHA:-$(git -C "${AFTERBURNER_PATH:-$HOME/workspace/afterburner}" rev-parse --short HEAD 2>/dev/null || echo "unknown")}"
      export ANNOTATIONS="${ANNOTATIONS:-Local dev build: ${SUT_VERSION}}"
      export JMETER_TEST="${JMETER_TEST:-webshop-*.jmx}"
      restart_afterburner
      break
    ;;
    *)
      echo "Error: Unsupported parameter '$1'" >&2
      echo "Valid options are: 'baseline', 'cpu', 'backend', 'pool', 'backend-delay', 'stresstest', and 'custom'."
      exit 1
      shift
      break
    ;;
  esac
done

# wait for services to be healthy
echo "Waiting for services to be ready..."
wait_for_service() {
    local service=$1
    local max_attempts=30  # 2 minutes timeout (30 * 4 seconds)
    local attempt=1

    echo "Waiting for $service to be healthy..."
    while [ $attempt -le $max_attempts ]; do
        if docker compose -f "$COMPOSE_FILE" ps "$service" | grep -q "Up"; then
            echo "$service is healthy!"
            return 0
        fi
        echo "Attempt $attempt/$max_attempts: $service not ready yet..."
        sleep 4
        attempt=$((attempt + 1))
    done
    echo "Timeout waiting for $service to become healthy"
    return 1
}

if ! wait_for_service "afterburner-fe"; then
    echo "Frontend service failed to become healthy"
    exit 1
fi

if ! wait_for_service "afterburner-be"; then
    echo "Backend service failed to become healthy"
    exit 1
fi

# Restart jmetertest container to ensure clean state.
# Build on the docker-driver builder: a docker-container builder (buildx multi-arch, k6, etc.)
# has to export the whole image as an OCI tarball and pipe it into the daemon, which stalls on
# this image. Override BUILDX_BUILDER to use a different one deliberately.
echo "Restarting jmetertest container..."
export BUILDX_BUILDER="${BUILDX_BUILDER:-$(docker context show)}"
docker compose -f "$COMPOSE_FILE" down jmetertest
docker compose -f "$COMPOSE_FILE" up -d --build jmetertest

# Wait for jmetertest container to be ready
if ! wait_for_service "jmetertest"; then
    echo "JMeter test container failed to become healthy"
    exit 1
fi

# Create output directories
docker compose -f "$COMPOSE_FILE" exec jmetertest mkdir -p /tests/target/results /tests/target/reports

# Run JMeter tests via perfana-cli
echo "Running JMeter load test: ${JMETER_TEST} with SUT_VERSION=${SUT_VERSION}"
docker compose -f "$COMPOSE_FILE" exec \
  -e SUT_VERSION="${SUT_VERSION}" \
  -e GIT_SHA="${GIT_SHA}" \
  -e ANNOTATIONS="${ANNOTATIONS}" \
  -e JMETER_TEST="${JMETER_TEST}" \
  -e JMETER_DURATION="${JMETER_DURATION}" \
  -e JMETER_THREADS="${JMETER_THREADS}" \
  -e JMETER_RAMP_TIME="${JMETER_RAMP_TIME}" \
  -e PERFANA_API_KEY="${PERFANA_API_KEY}" \
  jmetertest perfana-cli run start \
    --config "${PERFANA_CONFIG}" \
    --version "${SUT_VERSION}" \
    --annotation "${ANNOTATIONS}"

EXIT_CODE=$?

if [ $EXIT_CODE -eq 0 ]; then
    echo ""
    echo "=========================================="
    # perfana-cli also exits with 0 when Perfana aborts the run, so this is not a verdict.
    echo "JMeter test ended. Perfana shows the result of the run."
    echo "=========================================="
else
    echo ""
    echo "=========================================="
    echo "JMeter test failed!"
    echo "=========================================="
  fi

exit $EXIT_CODE

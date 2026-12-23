#!/bin/bash
set -e

# =============================================================================
# scripts/dev.sh - Worktree-aware development environment orchestrator
# =============================================================================
#
# PURPOSE:
#   Enable parallel development across multiple git worktrees by providing
#   each worktree with an isolated, fully-functional development environment.
#
# WHAT IT DOES:
#   1. Computes a unique worker port (8700-8799) from the worktree path hash
#   2. Provisions sanitized production D1/R2 only when local state is absent
#   3. Requires real Clerk authentication; never copies Worker secrets
#   4. Generates web .env.local with a reachable API URL
#   5. Starts a public dev proxy when non-localhost access is needed
#   6. Starts the new API (apps/api) on its cleaned local copy, for screens rebuilt on /v1
#   7. Builds, installs, and launches the native iOS app in Apple Simulator
#   8. Starts all other services via turbo
#
# USAGE:
#   bun run dev:worktree                                # Normal usage
#   ZINE_WORKER_PORT=8888 bun run dev:worktree          # Override port
#   ZINE_DEV_HOST=100.92.242.50 bun run dev:worktree    # Override mobile/API host
#   ZINE_API_PORT=8890 bun run dev:worktree             # Override public API port
#   bun run dev:reset && bun run dev:worktree          # Back up and provision fresh data
#
# =============================================================================

# Hold one pool simulator for as long as this dev stack runs (docs/simulators.md).
if [ -z "$ZINE_SIMULATOR_NAME$ZINE_SIMULATOR_UDID" ] && [ "$(uname -s)" = "Darwin" ]; then
  exec ./scripts/sim-pool run -- bash "$0" "$@"
fi

WORKTREE_PATH=$(pwd)
MAIN_WORKTREE=$(git worktree list | head -1 | awk '{print $1}')
STATE_DIR="apps/worker/.wrangler/state"

# -----------------------------------------------------------------------------
# Port Assignment: Deterministic from worktree path (with manual override)
# -----------------------------------------------------------------------------
# Function to check if a port is in use
port_in_use() {
    command -v lsof >/dev/null 2>&1 && lsof -i :$1 >/dev/null 2>&1
}

# Function to find an available port starting from a base
find_available_port() {
    local base=$1
    local max_attempts=100
    local port=$base
    
    for ((i=0; i<max_attempts; i++)); do
        if ! port_in_use $port; then
            echo $port
            return 0
        fi
        port=$((port + 1))
        # Wrap around within 8700-8799 range for worker ports
        if [ $port -ge 8800 ]; then
            port=8700
        fi
    done
    
    # Fallback: return original and let wrangler fail with clear error
    echo $base
    return 1
}

# Function to find the next available port without range wrapping.
find_available_port_from() {
    local base=$1
    local max_attempts=${2:-100}
    local port=$base

    for ((i=0; i<max_attempts; i++)); do
        if ! port_in_use $port; then
            echo $port
            return 0
        fi
        port=$((port + 1))
    done

    echo $base
    return 1
}

# Function to determine the host web and physical-device clients should use.
# Prefers an explicit override, then the current Tailscale IPv4, and falls
# back to localhost for simulator-only development.
resolve_dev_host() {
    if [ -n "$ZINE_DEV_HOST" ]; then
        echo "$ZINE_DEV_HOST"
        return 0
    fi

    if command -v tailscale >/dev/null 2>&1; then
        local tailscale_ip
        tailscale_ip=$(tailscale ip -4 2>/dev/null | head -n 1 | tr -d '\r')
        if [ -n "$tailscale_ip" ]; then
            echo "$tailscale_ip"
            return 0
        fi
    fi

    echo "localhost"
}

PORT_OFFSET=$(($(echo "$WORKTREE_PATH" | cksum | awk '{print $1}') % 100))

if [ -n "$ZINE_WORKER_PORT" ]; then
  WORKER_PORT=$ZINE_WORKER_PORT
else
  PREFERRED_PORT=$((8700 + PORT_OFFSET))
  WORKER_PORT=$(find_available_port $PREFERRED_PORT)
  
  if [ "$WORKER_PORT" != "$PREFERRED_PORT" ]; then
    echo "   ℹ️  Port $PREFERRED_PORT in use, using $WORKER_PORT instead"
  fi
fi

# Wrangler defaults every local Worker inspector to 9229. Turbo starts the
# primary Worker and X archive Worker together, so give each one a stable,
# worktree-specific inspector port to prevent one runtime from blocking the
# other before its HTTP server starts.
WORKER_INSPECTOR_PORT=$(find_available_port_from $((9200 + PORT_OFFSET)))
X_ARCHIVE_INSPECTOR_PORT=$(find_available_port_from $((9300 + PORT_OFFSET)))
X_ARCHIVE_PORT=$(find_available_port_from "${X_ARCHIVE_PORT:-8890}")
# The new API (apps/api, /v1). Native screens rebuilt on the new backend read it on loopback.
NEXT_API_PORT=$(find_available_port_from "${ZINE_NEXT_API_PORT:-$((8900 + PORT_OFFSET))}")
NEXT_API_INSPECTOR_PORT=$(find_available_port_from $((9400 + PORT_OFFSET)))
NEXT_API_URL="http://localhost:$NEXT_API_PORT"

# Web port: 5173 for main, 8200+ for worktrees
if [ "$WORKTREE_PATH" = "$MAIN_WORKTREE" ]; then
  WEB_PORT=5173
else
  PREFERRED_WEB=$((8200 + PORT_OFFSET))
  WEB_PORT=$(find_available_port_from $PREFERRED_WEB)
  if [ "$WEB_PORT" != "$PREFERRED_WEB" ]; then
    echo "   ℹ️  Web port $PREFERRED_WEB in use, using $WEB_PORT instead"
  fi
fi

DEV_HOST=$(resolve_dev_host)
PUBLIC_API_PORT=$WORKER_PORT
PUBLIC_API_NOTE=""

if [ "$DEV_HOST" != "localhost" ]; then
  if [ -n "$ZINE_API_PORT" ]; then
    PUBLIC_API_PORT=$ZINE_API_PORT
  else
    PUBLIC_API_PORT=$(find_available_port_from $((WORKER_PORT + 100)))
  fi
  PUBLIC_API_NOTE=" (proxy -> http://localhost:$WORKER_PORT)"
fi

API_BASE_URL="http://$DEV_HOST:$PUBLIC_API_PORT"

echo "🚀 Zine Dev Environment"
echo "   Worktree: $WORKTREE_PATH"
echo "   Main:     $MAIN_WORKTREE"
echo "   Worker:   http://localhost:$WORKER_PORT"
if [ "$DEV_HOST" != "localhost" ]; then
  echo "   API:      $API_BASE_URL$PUBLIC_API_NOTE"
  echo "   Web:      http://$DEV_HOST:$WEB_PORT"
else
  echo "   API:      $API_BASE_URL"
  echo "   Web:      http://localhost:$WEB_PORT"
fi
echo "   New API:  $NEXT_API_URL (apps/api, cleaned local copy)"

# Port conflict detection is now handled above in find_available_port

# -----------------------------------------------------------------------------
# Production-shaped data: provision only absent state, preserve existing edits.
# -----------------------------------------------------------------------------
bun run ./scripts/prepare-local-data.mjs

# Apply any pending database migrations (branch may have migrations not in main's DB)
if [ -d "$STATE_DIR" ]; then
    echo "   🔄 Checking for pending database migrations..."
    MIGRATION_OUTPUT=$(cd apps/worker && bun wrangler d1 migrations apply DB --local 2>&1)
    if echo "$MIGRATION_OUTPUT" | grep -q "Migrations to be applied"; then
        echo "$MIGRATION_OUTPUT" | grep -E "(Migrations to be applied|✅|name)" | head -10
        echo "   ✓ Migrations applied"
    else
        echo "   ✓ Database schema up to date"
    fi
fi

# -----------------------------------------------------------------------------
# New API data: a cleaned copy of the nightly backup (apps/api/docs/environments.md).
# Pulled only when absent; local edits are kept. Production is never read directly.
# -----------------------------------------------------------------------------
NEXT_API_DATA="apps/api/.local-data/dev"
NEXT_API_TOKEN=""
if [ ! -f "$NEXT_API_DATA/token" ]; then
    if [ -n "$CLOUDFLARE_API_TOKEN" ]; then
        echo "   📦 Pulling the new API's cleaned local copy (bun run local:pull)..."
        if ! bun run --cwd apps/api local:pull; then
            echo "   ⚠️  local:pull failed; screens on the new API will show a connection error."
        fi
    else
        echo "   ⚠️  No new API copy. Run 'bun run --cwd apps/api local:pull' with CLOUDFLARE_API_TOKEN set;"
        echo "      until then, screens on the new API show a connection error."
    fi
fi
if [ -f "$NEXT_API_DATA/token" ]; then
    NEXT_API_TOKEN=$(tr -d '[:space:]' < "$NEXT_API_DATA/token")
fi

# -----------------------------------------------------------------------------
# Secret Files Management
# -----------------------------------------------------------------------------

# Credentials are supplied via secretsctl when a particular integration needs them.
# Never copy or symlink production Worker secrets into a local environment.
if [ -L apps/worker/.dev.vars ]; then
    echo "Removing obsolete cross-worktree Worker secrets symlink (target preserved)."
    rm apps/worker/.dev.vars
fi

# --- Web Secrets ---
CURRENT_WEB_ENV_BACKUP=""
if [ -f apps/web/.env.local ]; then
    CURRENT_WEB_ENV_BACKUP=$(mktemp)
    cp apps/web/.env.local "$CURRENT_WEB_ENV_BACKUP"
fi

echo "   📝 Generating apps/web/.env.local ($API_BASE_URL)..."
mkdir -p apps/web

WEB_ENV_SOURCE_FILE=""
if [ -n "$CURRENT_WEB_ENV_BACKUP" ] && [ -f "$CURRENT_WEB_ENV_BACKUP" ]; then
    WEB_ENV_SOURCE_FILE="$CURRENT_WEB_ENV_BACKUP"
fi

cat > apps/web/.env.local << EOF
# Auto-generated by scripts/dev.sh for the web channel
VITE_API_URL=$API_BASE_URL
EOF

if [ -n "$WEB_ENV_SOURCE_FILE" ]; then
    grep -v -E "^(VITE_API_URL|VITE_TEST_AUTH_BYPASS)=|^VITE_CLERK_PUBLISHABLE_KEY=[[:space:]]*$" "$WEB_ENV_SOURCE_FILE" | \
        grep -v "^#" | grep -v "^$" >> apps/web/.env.local 2>/dev/null || true
    echo "   ✓ Copied web secrets from existing apps/web/.env.local"
else
    echo "   ℹ️  Web login requires VITE_CLERK_PUBLISHABLE_KEY for an approved local-origin Clerk instance"
fi

if [ -n "$CURRENT_WEB_ENV_BACKUP" ] && [ -f "$CURRENT_WEB_ENV_BACKUP" ]; then
    rm -f "$CURRENT_WEB_ENV_BACKUP"
fi

# -----------------------------------------------------------------------------
# Export and Start Services
# -----------------------------------------------------------------------------
export ZINE_LOCAL_API_URL="$API_BASE_URL"
export WORKER_PORT
export WORKER_INSPECTOR_PORT
export X_ARCHIVE_PORT
export X_ARCHIVE_INSPECTOR_PORT
export WEB_PORT
export ZINE_NEXT_LOCAL_API_URL="$NEXT_API_URL"
export ZINE_NEXT_API_LOCAL_TOKEN="$NEXT_API_TOKEN"

source ./scripts/dev-processes.sh

if [ -n "$NEXT_API_TOKEN" ]; then
  echo "   🧭 Starting the new API on $NEXT_API_PORT..."
  NEXT_API_PORT="$NEXT_API_PORT" NEXT_API_INSPECTOR_PORT="$NEXT_API_INSPECTOR_PORT" \
    bun run --cwd apps/api local:dev &
  NEXT_API_PID=$!
fi

if [ "$PUBLIC_API_PORT" != "$WORKER_PORT" ]; then
  echo "   🔀 Starting API proxy on $PUBLIC_API_PORT -> $WORKER_PORT..."
  ZINE_PROXY_HOST=0.0.0.0 \
    ZINE_PROXY_PORT="$PUBLIC_API_PORT" \
    ZINE_PROXY_TARGET_HOST=127.0.0.1 \
    ZINE_PROXY_TARGET_PORT="$WORKER_PORT" \
    node ./scripts/dev-worker-proxy.mjs &
  PROXY_PID=$!
fi

echo ""
echo "   Starting services..."
echo ""

# apps/api's own `dev` (production config, empty state, fixed port) is replaced by local:dev above.
bun run dev -- --filter='!@zine/api' &
SERVICES_PID=$!

echo "   📱 Building and launching Zine in Apple Simulator..."
bash ./scripts/ios-simulator.sh &
IOS_SIMULATOR_PID=$!
wait "$IOS_SIMULATOR_PID"
IOS_SIMULATOR_PID=""

wait "$SERVICES_PID"

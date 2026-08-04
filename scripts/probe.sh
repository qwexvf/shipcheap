#!/usr/bin/env bash
# Collect deployment-relevant signals from a repo in one pass.
# Usage: probe.sh [repo-path]
# Output is grouped and terse; read it alongside references/detection.md.

set -uo pipefail
ROOT="${1:-.}"
cd "$ROOT" 2>/dev/null || { echo "probe: cannot cd to $ROOT" >&2; exit 1; }

SKIP_DIRS=(.git node_modules target dist build .venv vendor _build deps .next .expo .turbo coverage)
SKIP_FILES=('*.lock' '*.lockb' 'package-lock.json' 'yarn.lock' 'pnpm-lock.yaml' 'Cargo.lock'
            'poetry.lock' 'go.sum' '*.min.js' '*.map' '*.tsbuildinfo' '*.snap' '*.svg')
# Prose files carry real architectural signal (READMEs describe the design) but they crowd out
# source in the output. Excluded only from checks that are strictly about code behaviour.
SKIP_PROSE=('*.md' '*.mdx' '*.txt' '*.rst')

if command -v rg >/dev/null 2>&1; then
  RG_GLOBS=()
  for d in "${SKIP_DIRS[@]}"; do RG_GLOBS+=(-g "!$d"); done
  for f in "${SKIP_FILES[@]}"; do RG_GLOBS+=(-g "!$f"); done
  RG_CODE=("${RG_GLOBS[@]}")
  for f in "${SKIP_PROSE[@]}"; do RG_CODE+=(-g "!$f"); done
  SEARCHN() { rg --hidden --no-messages -n --max-count 3 --max-columns 200 "${RG_GLOBS[@]}" -e "$1" . 2>/dev/null | head -8; }
  SEARCH_CODE() { rg --hidden --no-messages -n --max-count 2 --max-columns 200 "${RG_CODE[@]}" -e "$1" . 2>/dev/null | head -8; }
else
  GREP_EX=()
  for d in "${SKIP_DIRS[@]}"; do GREP_EX+=("--exclude-dir=$d"); done
  for f in "${SKIP_FILES[@]}"; do GREP_EX+=("--exclude=$f"); done
  GREP_CODE=("${GREP_EX[@]}")
  for f in "${SKIP_PROSE[@]}"; do GREP_CODE+=("--exclude=$f"); done
  SEARCHN() { grep -rIn -E "${GREP_EX[@]}" "$1" . 2>/dev/null | cut -c1-200 | head -8; }
  SEARCH_CODE() { grep -rIn -E "${GREP_CODE[@]}" "$1" . 2>/dev/null | cut -c1-200 | head -8; }
fi

sec() { printf '\n== %s ==\n' "$1"; }

# For checks where finding NOTHING is the finding. $2 is the message to print when empty.
# Code-only: prose files would produce false reassurance (a README mentioning $PORT proves
# nothing about what the app actually does).
SEARCHN_OR() {
  local out; out="$(SEARCH_CODE "$1")"
  if [ -n "$out" ]; then printf '%s\n' "$out"; else printf '>> %s\n' "$2"; fi
}

printf '### probe: %s\n' "$(pwd)"

sec "manifests (depth 2)"
find . -maxdepth 2 -not -path '*/node_modules/*' -not -path '*/.git/*' \( \
  -name package.json -o -name 'bun.lock*' -o -name 'deno.json*' -o -name go.mod -o -name Cargo.toml \
  -o -name gleam.toml -o -name mix.exs -o -name rebar.config -o -name requirements.txt \
  -o -name pyproject.toml -o -name Pipfile -o -name Gemfile -o -name composer.json \
  -o -name pom.xml -o -name 'build.gradle*' -o -name pubspec.yaml -o -name '*.csproj' \
  -o -name CMakeLists.txt -o -name project.godot \) 2>/dev/null | sed 's|^\./||' | head -25

sec "existing deploy config"
for f in wrangler.toml wrangler.json wrangler.jsonc fly.toml render.yaml vercel.json netlify.toml \
         app.yaml Procfile railway.json railway.toml Dockerfile Containerfile docker-compose.yml \
         docker-compose.yaml compose.yaml Caddyfile nginx.conf k8s helm .github/workflows; do
  [ -e "$f" ] && echo "$f"
done

sec "monorepo services"
if [ -f package.json ]; then
  grep -A6 '"workspaces"' package.json 2>/dev/null | head -10
fi
[ -f turbo.json ] && echo "turbo.json present"
[ -f pnpm-workspace.yaml ] && cat pnpm-workspace.yaml
for d in */; do
  for m in package.json go.mod Cargo.toml gleam.toml mix.exs pyproject.toml; do
    [ -f "$d$m" ] && echo "service: $d ($m)"
  done
done 2>/dev/null | head -20

sec "server entrypoint / listen call"
SEARCHN '\.listen\(|ListenAndServe|Deno\.serve|\bserve\(|uvicorn|FastAPI\(|actix_web::HttpServer|axum::serve|Plug\.Cowboy|Bandit|mist\.new|wisp_mist|http\.Server|Rack::|Hanami'

sec "PORT env (container hosts inject \$PORT — hardcoded port breaks deploy)"
SEARCHN_OR 'process\.env\.PORT|os\.Getenv\("PORT"\)|environ.*\bPORT\b|env!?\("PORT"\)|System\.get_env\("PORT"\)|ENV\["PORT"\]|getenv\("PORT"\)' \
  'BLOCKER for container hosts: app never reads $PORT. Cloud Run/Render/Fly/Railway inject it. See recipes.md Pre-deploy blockers.'
echo "-- hardcoded ports in code:"
SEARCH_CODE ':(3000|3001|4000|5000|8000|8080|8081|8787|9000)\b'

sec "bind address (must be 0.0.0.0 in a container, not 127.0.0.1)"
SEARCHN_OR '0\.0\.0\.0|\[::\]|127\.0\.0\.1|\blocalhost\b' \
  'no explicit bind found — check the framework default; many bind localhost only.'

sec "long-lived connections (websocket / sse / raw socket)"
SEARCHN 'WebSocket|websocket|socket\.io|wss?://|EventSource|text/event-stream|net\.Listen|TcpListener|UdpSocket|RTCPeerConnection|webtransport'

sec "database"
SEARCHN 'DATABASE_URL|POSTGRES|MYSQL_|MONGO_URI|REDIS_URL|libsql|sqlite|new Pool\(|createClient\(|PrismaClient|drizzle\(|sqlx::|Ecto\.Repo'
ls -d migrations db/migrate prisma drizzle priv/repo/migrations supabase 2>/dev/null

sec "local filesystem writes (ephemeral-fs risk)"
SEARCHN 'fs\.writeFile|fs\.createWriteStream|os\.MkdirAll|os\.Create\(|multer|diskStorage|tempfile|NamedTemporaryFile'

sec "in-memory shared state (breaks on scale-to-zero / multi-instance)"
SEARCHN '^(const|let|var) [a-zA-Z_]+ = new (Map|Set)\(|globalThis\.[a-zA-Z_]+ *=|sync\.Map|lazy_static!|OnceCell|OnceLock|:ets\.new|Agent\.start|@lru_cache'

sec "heavy cpu / big image"
SEARCHN '\b(require|from|import)\b.*\b(sharp|ffmpeg|puppeteer|playwright|chromium|libvips|tesseract|pdfkit|onnxruntime|torch|transformers|cv2|opencv)\b|"(sharp|puppeteer|playwright|pdfkit|onnxruntime-node)":|\bffmpeg\b.*-i\b'

sec "scheduled work"
SEARCHN 'node-cron|APScheduler|celery|sidekiq|setInterval\(|cron\.schedule|crons ='
[ -d .github/workflows ] && grep -rn 'schedule:' .github/workflows 2>/dev/null | head -5

sec "frontend / framework"
if command -v rg >/dev/null 2>&1; then
  rg --no-messages -n '"(next|nuxt|astro|vite|expo|react-native|@sveltejs/kit|@remix-run/[a-z]+|@tamagui/[a-z-]+)":' \
     -g 'package.json' -g '!node_modules' . 2>/dev/null | head -12
else
  grep -rn -E '"(next|nuxt|astro|vite|expo|react-native|@sveltejs/kit|@remix-run/[a-z]+)":' --include=package.json \
     --exclude-dir=node_modules . 2>/dev/null | head -12
fi
for d in dist build .output/public public web/dist client/dist; do [ -d "$d" ] && echo "build output: $d"; done
echo "-- wasm / game export artifacts (largest first):"
find . -maxdepth 4 -not -path '*/node_modules/*' -not -path '*/.git/*' \
  \( -name '*.wasm' -o -name '*.pck' -o -name '*.unityweb' \) -size +1M \
  -printf '%s\t%p\n' 2>/dev/null | sort -rn | head -5 | \
  awk -F'\t' '{printf "%.1fMB\t%s\n", $1/1048576, $2}'
grep -rl 'Cross-Origin-Embedder-Policy' . --include='_headers' --include='*.toml' \
  --include='*.json' --exclude-dir=node_modules 2>/dev/null | head -3

sec "secrets (names only, no values)"
for f in .env.example .env.sample .env.template env.example; do
  [ -f "$f" ] && { echo "--- $f"; grep -oE '^[A-Za-z_][A-Za-z0-9_]*' "$f" | head -40; }
done

sec "size (source only — deps/build excluded; deploy artifact size is what matters)"
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "tracked files: $(git ls-files | wc -l)"
  git ls-files -z 2>/dev/null | du -chb --files0-from=- 2>/dev/null | tail -1 | \
    awk '{printf "tracked bytes: %.1fMB\n", $1/1048576}'
else
  EX=(); for d in "${SKIP_DIRS[@]}"; do EX+=(--exclude="$d"); done
  du -sh "${EX[@]}" . 2>/dev/null | tail -1
fi

printf '\n### end probe\n'

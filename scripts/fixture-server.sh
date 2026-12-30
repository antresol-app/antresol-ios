#!/usr/bin/env bash
# A throwaway Vault server with a tiny generated library, for the app's
# fixture captures and integration tests.
#
#   scripts/fixture-server.sh          start on 127.0.0.1:<free port>
#   scripts/fixture-server.sh --lan    listen on 0.0.0.0 (a phone on the LAN can reach it)
#   scripts/fixture-server.sh --stop   kill it and delete its temp dirs
#
# Prints `VAULT_FIXTURE_URL=<url>` when the library is scanned. Profiles:
# «Админ» (password fixture-admin) and the passwordless kid «Ребёнок».
# Everything lives in one mktemp directory; nothing else is touched.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
core=${ANTRESOL:-$repo/../antresol}  # the public server, built for the fixtures
fixtures="$repo/scripts/fixtures"
pointer="${TMPDIR:-/tmp}/vault-fixture-server.current"
ADMIN_PASSWORD=fixture-admin

stop() {
  [ -f "$pointer" ] || { echo "fixture server: not running"; return 0; }
  root=$(cat "$pointer")
  if [ -f "$root/pid" ]; then
    pid=$(cat "$root/pid")
    kill "$pid" 2>/dev/null || true
    for _ in $(seq 1 50); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
    kill -9 "$pid" 2>/dev/null || true
  fi
  case "$root" in
    "${TMPDIR:-/tmp}"/vault-fixture.*) rm -rf "$root" ;;
  esac
  rm -f "$pointer"
  echo "fixture server: stopped"
}

listen_host=127.0.0.1
case "${1:-}" in
  --stop) stop; exit 0 ;;
  --lan) listen_host=0.0.0.0 ;;
  "") ;;
  *) echo "usage: $0 [--lan|--stop]" >&2; exit 2 ;;
esac

if [ -f "$pointer" ] && [ -f "$(cat "$pointer")/pid" ] && kill -0 "$(cat "$(cat "$pointer")/pid")" 2>/dev/null; then
  echo "fixture server: already running"
  cat "$(cat "$pointer")/url"
  exit 0
fi

for tool in ffmpeg curl python3; do
  command -v "$tool" >/dev/null || { echo "fixture server: $tool is required" >&2; exit 1; }
done

(cd "$core" && make build >/dev/null)

root=$(mktemp -d "${TMPDIR:-/tmp}/vault-fixture.XXXXXX")
echo "$root" > "$pointer"
started=0
trap '[ "$started" = 1 ] || { echo "fixture server: failed, cleaning up" >&2; stop >/dev/null; }' EXIT
data="$root/data"
media="$root/media-root"
mkdir -p "$data" "$media" "$root/import"

ff() { ffmpeg -hide_banner -loglevel error -y "$@"; }
free_port() { python3 -I -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()'; }

srt() {
  cat > "$1" <<'EOF'
1
00:00:00,500 --> 00:00:03,000
Привет из субтитров

2
00:00:03,500 --> 00:00:05,500
Вторая реплика
EOF
}

video="testsrc2=size=320x180:rate=24:duration=6"
tone="sine=frequency=440:sample_rate=48000:duration=6"

# Movies
m="$media/media/movies"
d1="$m/Fixture One (2020)"; mkdir -p "$d1"
srt "$root/sub.srt"
ff -f lavfi -i "$video" -f lavfi -i "$tone" -i "$root/sub.srt" -map 0:v -map 1:a -map 2:s \
  -c:v libx264 -preset veryfast -pix_fmt yuv420p -c:a ac3 -b:a 128k -c:s srt -metadata:s:s:0 language=eng \
  "$d1/Fixture One (2020).mkv"
srt "$d1/Fixture One (2020).ru.srt"

# Local artwork and an NFO plot for the hero, the cards and the item page
# (the server finds poster.jpg / fanart.jpg next to the media; no TMDB here).
art() { # dir c0 c1
  ff -f lavfi -i "gradients=s=1280x720:c0=$2:c1=$3:x0=0:y0=0:x1=1280:y1=720:d=1" -frames:v 1 -q:v 4 "$1/fanart.jpg"
  cp "$fixtures/cover.jpg" "$1/poster.jpg"
}
art "$d1" 0x1d3557 0x0a84ff
cat > "$d1/Fixture One (2020).nfo" <<'EOF'
<movie>
  <title>Fixture One</title>
  <year>2020</year>
  <plot>Тестовый фильм из шести секунд: цветные полосы, тон 440 Гц и две реплики субтитров. Нужен, чтобы приложение показывало настоящую карточку фильма с описанием, а снимки экрана получались одинаковыми на любом Mac.</plot>
  <mpaa>12+</mpaa>
</movie>
EOF

d2="$m/Fixture Two (2021)"; mkdir -p "$d2"
ff -f lavfi -i "$video" -f lavfi -i "$tone" -f lavfi -i "sine=frequency=660:sample_rate=48000:duration=6" -i "$root/sub.srt" \
  -map 0:v -map 1:a -map 2:a -map 3:s \
  -c:v libx265 -preset ultrafast -pix_fmt yuv420p10le -x265-params log-level=error \
  -c:a:0 eac3 -b:a:0 192k -c:a:1 aac -ac:a:1 2 -b:a:1 96k -c:s srt \
  -metadata:s:a:0 language=rus -metadata:s:a:1 language=eng -metadata:s:s:0 language=rus \
  "$d2/Fixture Two (2021).mkv"

d3="$m/Fixture Three (2022)"; mkdir -p "$d3"
ff -f lavfi -i "$video" -f lavfi -i "$tone" -c:v libx264 -preset veryfast -pix_fmt yuv420p \
  -c:a aac -b:a 96k -movflags +faststart -shortest "$d3/Fixture Three (2022).mp4"

# Series
s="$media/media/series/Fixture Show/Season 01"; mkdir -p "$s"
for e in 01 02; do
  ff -f lavfi -i "$video" -f lavfi -i "$tone" -c:v libx264 -preset veryfast -pix_fmt yuv420p \
    -c:a aac -b:a 96k -shortest "$s/Fixture Show S01E$e.mkv"
done

art "$media/media/series/Fixture Show" 0x3a0ca3 0xff375f

# Music
a="$media/media/music/Fixture Artist/Fixture Album (2020)"; mkdir -p "$a"
cp "$fixtures/cover.jpg" "$a/cover.jpg"
track() { # frequency codec title n file
  ff -f lavfi -i "sine=frequency=$1:duration=5" -c:a "$2" -metadata "artist=Fixture Artist" \
    -metadata "album_artist=Fixture Artist" -metadata "album=Fixture Album" -metadata "date=2020" \
    -metadata "title=$3" -metadata "track=$4/3" "$a/$5"
}
track 330 aac One 1 "01 One.m4a"
track 440 flac Two 2 "02 Two.flac"
track 550 flac Three 3 "03 Three.flac"

# Audiobook: two parts, two chapters each
b="$media/media/books/audiobooks/Fixture Author/Fixture Book"; mkdir -p "$b"
for p in 1 2; do
  cat > "$root/chapters$p.txt" <<EOF
;FFMETADATA1
title=Fixture Book
artist=Fixture Author
album=Fixture Book
track=$p
[CHAPTER]
TIMEBASE=1/1000
START=0
END=4000
title=Part $p Chapter 1
[CHAPTER]
TIMEBASE=1/1000
START=4000
END=8000
title=Part $p Chapter 2
EOF
  ff -f lavfi -i "sine=frequency=$((300 + p * 100)):duration=8" -i "$root/chapters$p.txt" \
    -map 0:a -map_metadata 1 -map_chapters 1 -c:a aac -b:a 64k -f mp4 "$b/part$p.m4b"
done
cp "$fixtures/cover.jpg" "$b/cover.jpg"

# Books and manga
mkdir -p "$media/media/books/ebooks" "$media/media/books/manga"
cp "$fixtures/tiny.epub" "$fixtures/tiny-cp1251.fb2" "$media/media/books/ebooks/"
# a stem of its own, so the PDF is a book of its own (not a second format of tiny.epub)
cp "$fixtures/tiny.pdf" "$media/media/books/ebooks/Фикстурный Автор - Крошечный PDF.pdf"
cp "$fixtures/tiny.cbz" "$media/media/books/manga/"

port=$(free_port)
url="http://127.0.0.1:$port"
if [ "$listen_host" = 0.0.0.0 ]; then
  lan=$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null || echo 127.0.0.1)
  url="http://$lan:$port"
fi

# discovery (a phone finding the server on the LAN) only where a phone can reach it
discovery=off
[ "$listen_host" = 0.0.0.0 ] && discovery=on

# Offline as in web/e2e/vault.ts: nothing reaches the internet.
env VAULT_LISTEN="$listen_host:$port" \
  VAULT_DATA_DIR="$data" \
  VAULT_MEDIA_ROOT="$media" \
  VAULT_DISCOVERY="$discovery" \
  VAULT_TMDB_KEY= \
  VAULT_MUSICBRAINZ_BASEURL=off \
  VAULT_COVERART_BASEURL=off \
  VAULT_OPENLIBRARY_BASEURL=off \
  VAULT_OPENLIBRARY_COVERS_BASEURL=off \
  VAULT_WIKIDATA_BASEURL=off \
  VAULT_IMDB_RATINGS_URL=off \
  VAULT_SEGMENTS_ONLINE=off \
  VAULT_OPENSUBTITLES_BASEURL=off \
  VAULT_OPENSUBTITLES_KEY= \
  VAULT_GOODREADS_URL=off \
  VAULT_IMPORT_DIR="$root/import" \
  VAULT_JELLYFIN_LISTEN=off \
  nohup "$core/bin/vault" > "$root/server.log" 2>&1 &
echo $! > "$root/pid"

for _ in $(seq 1 100); do
  curl -fsS "http://127.0.0.1:$port/api/health" >/dev/null 2>&1 && break
  sleep 0.2
done
curl -fsS "http://127.0.0.1:$port/api/health" >/dev/null || { echo "fixture server: did not start, see $root/server.log" >&2; tail -20 "$root/server.log" >&2; exit 1; }

jar="$root/cookies"
api() { # method path [json]
  local args=(-fsS -X "$1" -b "$jar" -c "$jar" "http://127.0.0.1:$port$2")
  [ $# -ge 3 ] && args+=(-H 'Content-Type: application/json' --data "$3")
  curl "${args[@]}"
}
api POST /api/setup "{\"name\":\"Админ\",\"password\":\"$ADMIN_PASSWORD\"}" >/dev/null
api POST /api/users '{"name":"Ребёнок","maxRating":"12+","isKid":true}' >/dev/null
api POST /api/library/scan '{}' >/dev/null

movies=0
for _ in $(seq 1 120); do
  movies=$(api GET '/api/items?kind=movie' | python3 -I -c 'import json,sys; print(len(json.load(sys.stdin)["items"]))' 2>/dev/null || echo 0)
  [ "$movies" = 3 ] && break
  sleep 1
done
[ "$movies" = 3 ] || { echo "fixture server: scan listed $movies movies, want 3 (see $root/server.log)" >&2; exit 1; }

# The first scan (the startup pass and the one asked for above) must be over
# before anything new is written: music and books are walked after video.
wait_idle() {
  local idle=0
  for _ in $(seq 1 120); do
    idle=$(api GET /api/library/status |
      python3 -I -c 'import json,sys; s=json.load(sys.stdin); print(int(not s["running"] and not s["queued"] and bool(s.get("finishedAt"))))' 2>/dev/null || echo 0)
    [ "$idle" = 1 ] && return 0
    sleep 1
  done
  echo "fixture server: a library scan did not finish (see $root/server.log)" >&2
  exit 1
}
wait_idle

# A second album artist with a genre (shuffle, «Жанры»), added by a second
# scan so every id of the first scan stays the same on every run.
g="$media/media/music/Fixture Band/Fixture Rock (2021)"; mkdir -p "$g"
cp "$fixtures/cover.jpg" "$g/cover.jpg"
for n in 1 2 3; do
  ff -f lavfi -i "sine=frequency=$((200 + n * 120)):duration=5" -c:a aac -metadata "artist=Fixture Band" \
    -metadata "album_artist=Fixture Band" -metadata "album=Fixture Rock" -metadata "date=2021" -metadata "genre=Рок" \
    -metadata "title=Rock $n" -metadata "track=$n/3" "$g/0$n Rock $n.m4a"
done
api POST /api/library/scan '{}' >/dev/null
genres=0
for _ in $(seq 1 120); do
  genres=$(api GET /api/music/genres | python3 -I -c 'import json,sys; print(len(json.load(sys.stdin)["genres"]))' 2>/dev/null || echo 0)
  [ "$genres" = 1 ] && break
  sleep 1
done
[ "$genres" = 1 ] || { echo "fixture server: second scan listed $genres genres, want 1 (see $root/server.log)" >&2; exit 1; }
wait_idle

echo "VAULT_FIXTURE_URL=$url" | tee "$root/url"
started=1

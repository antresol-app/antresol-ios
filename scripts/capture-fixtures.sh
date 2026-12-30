#!/usr/bin/env bash
# Captures real API responses from the fixture server into the test fixtures
# (VaultKit/Tests/VaultCoreTests/Fixtures) and the demo-mode resources
# (VaultKit/Sources/VaultUI/Resources/Demo). An answer the fixture server can
# give is captured, not typed: add its endpoint here and re-run
# `make apple-fixtures`. What no capture writes is made by hand (README.md,
# «Captured fixtures»), and so is the demo data in `edited` below: captured
# once, then written over for the screens, and left alone here.
#
# Signs in as «Админ» and «Ребёнок» with POST /api/auth/token and reads with
# `Authorization: Bearer`. Every "token" value is replaced with "tok" before a
# file is written, so no real token is ever committed.
#
# Uses a running fixture server (VAULT_FIXTURE_URL or the one
# fixture-server.sh started); otherwise starts one and stops it afterwards.
#
# File names: the API path without /api/, "/" → "-", plus ".json"
# (/api/auth/token → auth-token.json). Demo mode serves them by the same rule.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/.." && pwd)
tests="$repo/VaultKit/Tests/VaultCoreTests/Fixtures"
demo="$repo/VaultKit/Sources/VaultUI/Resources/Demo"
pointer="${TMPDIR:-/tmp}/vault-fixture-server.current"
ADMIN_PASSWORD=fixture-admin
mkdir -p "$tests" "$demo"

url="${VAULT_FIXTURE_URL:-}"
started=0
if [ -z "$url" ] && [ -f "$pointer" ] && [ -f "$(cat "$pointer")/url" ]; then
  url=$(sed -n 's/^VAULT_FIXTURE_URL=//p' "$(cat "$pointer")/url")
fi
if [ -z "$url" ] || ! curl -fsS "$url/api/health" >/dev/null 2>&1; then
  url=$("$here/fixture-server.sh" | sed -n 's/^VAULT_FIXTURE_URL=//p')
  started=1
fi
trap '[ "$started" = 1 ] && "$here/fixture-server.sh" --stop >/dev/null' EXIT

# scrub: pretty-print, keep Cyrillic as is, replace every "token" value with "tok"
scrub() {
  python3 -I -c '
import json, sys
def walk(v):
    if isinstance(v, dict):
        return {k: ("tok" if k == "token" else walk(x)) for k, x in v.items()}
    if isinstance(v, list):
        return [walk(x) for x in v]
    return v
json.dump(walk(json.load(sys.stdin)), sys.stdout, ensure_ascii=False, indent=2)
print()'
}

# Demo files edited by hand since: longer texts, photos, genres, a cast, more to continue.
edited=" auth-token.json me.json profiles.json home.json items-movie.json items-series.json items-1.json items-4.json books-15.json "

# save <file name> <dirs…>: stdin → each dir
save() {
  local name=$1; shift
  local body
  body=$(scrub)
  for dir in "$@"; do
    if [ "$dir" = "$demo" ] && [[ $edited == *" $name "* ]]; then
      echo "kept     $name in the demo (edited by hand)"
      continue
    fi
    printf '%s\n' "$body" > "$dir/$name"
    echo "captured $name"
  done
}

get() { curl -fsS "$url$1"; }
bearer() { curl -fsS -H "Authorization: Bearer $1" "$url$2"; }
token_for() { # user id, password json value
  curl -fsS -X POST -H 'Content-Type: application/json' "$url/api/auth/token" \
    --data "{\"userId\":$1,\"password\":$2,\"device\":{\"id\":\"fixture-capture-0001\",\"name\":\"Fixture Mac\",\"model\":\"Mac15,3\",\"version\":\"1.0.0\"}}"
}
field() { python3 -I -c "import json,sys; print(json.load(sys.stdin)$1)"; }

profiles=$(get /api/profiles)
admin_id=$(printf '%s' "$profiles" | field '[0]["id"]')
kid_id=$(printf '%s' "$profiles" | python3 -I -c 'import json,sys; print(next(p["id"] for p in json.load(sys.stdin) if not p["hasPassword"]))')

admin_resp=$(token_for "$admin_id" "\"$ADMIN_PASSWORD\"")
kid_resp=$(token_for "$kid_id" '""')
admin=$(printf '%s' "$admin_resp" | field '["token"]')
kid=$(printf '%s' "$kid_resp" | field '["token"]')

get /api/health | save health.json "$tests" "$demo"
get /api/setup | save setup.json "$tests" "$demo"
printf '%s' "$profiles" | save profiles.json "$tests" "$demo"
printf '%s' "$admin_resp" | save auth-token.json "$tests" "$demo"
printf '%s' "$kid_resp" | save auth-token-kid.json "$tests"
bearer "$admin" /api/me | save me.json "$tests" "$demo"
bearer "$kid" /api/me | save me-kid.json "$tests"

# Browse. The admin's state first, so the shelves are not empty:
# «Продолжить» (Fixture One at 2.5 of 6 s), «Хочу посмотреть» (Fixture Two)
# and S01E01 watched (the series' next episode is S01E02). Idempotent.
send() { # method path json
  curl -fsS -X "$1" -H "Authorization: Bearer $admin" -H 'Content-Type: application/json' "$url$2" --data "$3" >/dev/null
}
id_of() { # kind title
  bearer "$admin" "/api/items?kind=$1&limit=500" |
    python3 -I -c "import json,sys; print(next(c['id'] for c in json.load(sys.stdin)['items'] if c['title'] == sys.argv[1]))" "$2"
}
movie_one=$(id_of movie "Fixture One")
movie_two=$(id_of movie "Fixture Two")
show=$(id_of series "Fixture Show")
send PUT "/api/progress/$movie_one" '{"positionMs":2500,"durationMs":6000}'
send POST "/api/watchlist/$movie_two" '{}'
ep1=$(bearer "$admin" "/api/items/$show" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["seasons"][0]["episodes"][0]["id"])')
send POST "/api/items/$ep1/watched" '{"watched":true}'

bearer "$admin" /api/home | save home.json "$tests" "$demo"
bearer "$admin" '/api/items?kind=movie&sort=recent&limit=100' | save items-movies.json "$tests"
bearer "$admin" "/api/items/$movie_one" | save item-movie.json "$tests"
bearer "$admin" "/api/items/$show" | save item-series.json "$tests"
bearer "$admin" '/api/search?q=Fixture' | save search.json "$tests" "$demo"
# demo mode: /api/items?kind=<k> → items-<k>.json, /api/items/<id> → items-<id>.json
bearer "$admin" '/api/items?kind=movie&sort=recent&limit=100' | save items-movie.json "$demo"
bearer "$admin" '/api/items?kind=series&sort=recent&limit=100' | save items-series.json "$demo"
for id in $(python3 -I -c 'import json,sys; print(" ".join(str(c["id"]) for c in json.load(open(sys.argv[1]))["items"]))' "$demo/items-movie.json") \
          $(python3 -I -c 'import json,sys; print(" ".join(str(c["id"]) for c in json.load(open(sys.argv[1]))["items"]))' "$demo/items-series.json"); do
  bearer "$admin" "/api/items/$id" | save "items-$id.json" "$demo"
done
# Playback, with the app's caps (PlayCaps.apple(av1: false)):
# Fixture Three (H.264/AAC MP4) plays direct; Fixture Two (HEVC 10-bit MKV,
# E-AC-3) is remuxed to HLS. The HLS session is stopped right after.
app_caps='{"videoCodecs":["h264","hevc"],"audioCodecs":["aac","mp3","ac3","eac3","alac"],"containers":["mp4","mov"],"hevcNeedsHvc1":true}'
file_of() { # item id → its first file id
  bearer "$admin" "/api/items/$1" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["files"][0]["id"])'
}
play() { # file id
  curl -fsS -X POST -H "Authorization: Bearer $admin" -H 'Content-Type: application/json' "$url/api/play/$1" \
    --data "{\"caps\":$app_caps,\"startSec\":0,\"quality\":\"auto\"}"
}
movie_three=$(id_of movie "Fixture Three")
play "$(file_of "$movie_three")" | save play-direct.json "$tests"
hls=$(play "$(file_of "$movie_two")")
printf '%s' "$hls" | save play-hls.json "$tests"
sid=$(printf '%s' "$hls" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["url"].split("/")[3])')
curl -fsS -X DELETE -H "Authorization: Bearer $admin" "$url/api/hls/$sid" >/dev/null || true
bearer "$admin" "/api/progress/$movie_one" | save progress.json "$tests"

# Music and audiobooks. The admin gets one playlist «Fixture Mix»
# with the album's tracks (created once, idempotent).
bearer "$admin" /api/music/home | save music-home.json "$tests" "$demo"
album=$(bearer "$admin" '/api/music/albums?limit=500' |
  python3 -I -c "import json,sys; print(next(c['id'] for c in json.load(sys.stdin)['items'] if c['title'] == 'Fixture Album'))")
album_json=$(bearer "$admin" "/api/music/albums/$album")
printf '%s' "$album_json" | save album.json "$tests"
printf '%s' "$album_json" | save "music-albums-$album.json" "$demo"
artist=$(printf '%s' "$album_json" | field '["artist"]["id"]')
artist_json=$(bearer "$admin" "/api/music/artists/$artist")
printf '%s' "$artist_json" | save artist.json "$tests"
printf '%s' "$artist_json" | save "music-artists-$artist.json" "$demo"
playlist=$(bearer "$admin" /api/music/playlists |
  python3 -I -c "import json,sys; print(next((str(p['id']) for p in json.load(sys.stdin)['items'] if p['name'] == 'Fixture Mix'), ''))")
if [ -z "$playlist" ]; then
  ids=$(printf '%s' "$album_json" | python3 -I -c 'import json,sys; print(",".join(str(t["id"]) for t in json.load(sys.stdin)["tracks"]))')
  playlist=$(curl -fsS -X POST -H "Authorization: Bearer $admin" -H 'Content-Type: application/json' "$url/api/music/playlists" \
    --data "{\"name\":\"Fixture Mix\",\"trackIds\":[$ids]}" | field '["id"]')
fi
bearer "$admin" "/api/music/playlists/$playlist" | save playlist.json "$tests"
bearer "$admin" "/api/music/playlists/$playlist" | save "music-playlists-$playlist.json" "$demo"
bearer "$admin" /api/music/playlists | save music-playlists.json "$demo"
# Shuffle and «Жанры»: the genre «Рок» is «Fixture Band —
# Fixture Rock» (3 tracks, from the fixture server's second scan).
bearer "$admin" '/api/music/shuffle?source=genre&genre=%D0%A0%D0%BE%D0%BA' | save music-shuffle.json "$tests" "$demo"
bearer "$admin" /api/music/genres | save music-genres.json "$tests" "$demo"
# «Избранное» and a search that finds songs: the album's
# second and third songs are starred for this capture only and unstarred
# right after, so the album captures above stay unstarred.
later=$(printf '%s' "$album_json" | python3 -I -c 'import json,sys; print(" ".join(str(t["id"]) for t in json.load(sys.stdin)["tracks"][1:3]))')
for t in $later; do send POST "/api/music/star/$t" '{}'; done
bearer "$admin" '/api/music/songs?starred=1&limit=100' | save music-songs-starred.json "$demo"
for t in $later; do curl -fsS -X DELETE -H "Authorization: Bearer $admin" "$url/api/music/star/$t" >/dev/null; done
# demo mode: /api/search?q=Two → search-two.json (DemoData.songsQuery)
bearer "$admin" '/api/search?q=Two' | save search-two.json "$demo"
book=$(bearer "$admin" '/api/books?kind=audiobook&limit=500' |
  python3 -I -c "import json,sys; print(next(c['id'] for c in json.load(sys.stdin)['items'] if c['title'] == 'Fixture Book'))")
book_json=$(bearer "$admin" "/api/books/$book")
printf '%s' "$book_json" | save audiobook.json "$tests"
printf '%s' "$book_json" | save "books-$book.json" "$demo"
# A FLAC track asked for at 128 kbit/s is transcoded: the headers of the
# Range probe (no Content-Length, Accept-Ranges: none, X-Vault-Transcode: 1).
flac=$(printf '%s' "$album_json" | python3 -I -c 'import json,sys; print(next(t["id"] for t in json.load(sys.stdin)["tracks"] if t["lossless"]))')
curl -sS -o /dev/null -D - -H "Authorization: Bearer $admin" -H 'Range: bytes=0-1' --max-time 10 \
  "$url/api/tracks/$flac/stream?accept=aac,alac,mp3,flac&maxBitRate=128" |
  tr -d '\r' | grep -iE '^(HTTP/|content-type|accept-ranges|x-content-duration|x-vault-transcode|content-length|cache-control)' |
  sed -E 's/^(HTTP\/[0-9.]+ [0-9]+).*/\1/' > "$tests/track-transcoded-headers.txt"
echo "captured track-transcoded-headers.txt"

# Books, PDF and manga. The admin's reading state first,
# idempotent: the PDF at page 2 of 3, the EPUB in «Хочу прочитать», the FB2
# read, the manga volume at page 2.
book_id() { # kind title
  bearer "$admin" "/api/books?kind=$1&limit=500" |
    python3 -I -c "import json,sys; print(next(c['id'] for c in json.load(sys.stdin)['items'] if c['title'] == sys.argv[1]))" "$2"
}
epub=$(book_id book "Крошечная книга")
pdf=$(book_id book "Крошечный PDF")
fb2=$(book_id book "Крошечная книга FB2")
manga=$(book_id comic "Фикстурная манга")
volume=$(bearer "$admin" "/api/books/$manga" | field '["volumes"][0]["id"]')
comic_file=$(bearer "$admin" "/api/books/$volume" | field '["readFileId"]')
send PUT "/api/progress/$pdf" '{"locator":"page:2","fraction":0.3333}'
send POST "/api/watchlist/$epub" '{}'
send POST "/api/items/$fb2/watched" '{"watched":true}'
send PUT "/api/progress/$volume" '{"locator":"page:2","fraction":0.6667}'
bearer "$admin" /api/books/home | save books-home.json "$tests" "$demo"
bearer "$admin" '/api/books?kind=book&sort=added&limit=100' | save books-ebooks.json "$tests"
bearer "$admin" "/api/books/$pdf" | save book.json "$tests"
bearer "$admin" "/api/books/$volume" | save comic-volume.json "$tests"
bearer "$admin" "/api/comics/$comic_file/pages" | save comic-pages.json "$tests"
# demo mode: /api/books?kind=<k> → books-<k>.json, /api/books/<id> → books-<id>.json
for k in book audiobook comic; do
  bearer "$admin" "/api/books?kind=$k&sort=added&limit=100" | save "books-$k.json" "$demo"
done
for id in $epub $pdf $fb2 $manga $volume; do
  bearer "$admin" "/api/books/$id" | save "books-$id.json" "$demo"
done
bearer "$admin" "/api/comics/$comic_file/pages" | save "comics-$comic_file-pages.json" "$demo"
# the demo readers: the volume's pages (comics/page-<n>.jpg) and the PDF
mkdir -p "$demo/comics" "$demo/books"
pages=$(field '["count"]' < "$demo/comics-$comic_file-pages.json")
for ((i = 0; i < pages; i++)); do
  curl -fsS -H "Authorization: Bearer $admin" "$url/api/comics/$comic_file/page/$i" -o "$demo/comics/page-$i.jpg"
  echo "captured comics/page-$i.jpg"
done
cp "$repo/scripts/fixtures/tiny.pdf" "$demo/books/tiny.pdf"

# Device copies: «Fixture Two» (HEVC 10-bit MKV) at 480 for this
# device. The POST answer (202 queued, or 200 when a copy is already there)
# and the status once the server reports it ready (polled for up to 120 s).
two_file=$(file_of "$movie_two")
curl -fsS -X POST -H "Authorization: Bearer $admin" -H 'Content-Type: application/json' "$url/api/device-copies" \
  --data "{\"fileId\":$two_file,\"quality\":\"480\"}" | save device-copy-request.json "$tests"
copy_id=$(field '["id"]' < "$tests/device-copy-request.json")
for _ in $(seq 1 120); do
  state=$(bearer "$admin" "/api/device-copies/$copy_id" | field '["state"]')
  [ "$state" = ready ] || [ "$state" = failed ] && break
  sleep 1
done
bearer "$admin" "/api/device-copies/$copy_id" | save device-copy-ready.json "$tests"

# the artwork the demo JSON points at (/api/images/<x> → Demo/images/<x>)
grep -rhoE '"/api/images/[^"]+"' "$demo"/*.json | tr -d '"' | sort -u | while read -r ref; do
  out="$demo/images/${ref#/api/images/}"
  mkdir -p "$(dirname "$out")"
  code=$(curl -sS -H "Authorization: Bearer $admin" "$url$ref" -o "$out.new" -w '%{http_code}')
  case $code in
    200) mv "$out.new" "$out"; echo "captured images/${ref#/api/images/}" ;;
    404) # a picture only the hand-made demo data names
      rm -f "$out.new"
      [ -f "$out" ] && echo "warning: the server has no images/${ref#/api/images/}, the old one stays" >&2 \
        || echo "warning: the server has no images/${ref#/api/images/}" >&2 ;;
    *) rm -f "$out.new"; echo "capture-fixtures: $ref answered $code" >&2; exit 1 ;;
  esac
done
find "$demo/images" -type d -empty -delete

# sign the capture devices out again (the fixture server may live on)
curl -fsS -X POST -H "Authorization: Bearer $admin" "$url/api/logout" >/dev/null || true
curl -fsS -X POST -H "Authorization: Bearer $kid" "$url/api/logout" >/dev/null || true

# (together-join.json is made by hand, with a made-up voice token)
if grep -rhoE --exclude=together-join.json '"token": *"[^"]*"' "$tests" "$demo" | grep -v '"tok"$'; then
  echo "capture-fixtures: a real token leaked into the fixtures" >&2
  exit 1
fi

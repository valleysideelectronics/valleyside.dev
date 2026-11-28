#!/usr/bin/env bash
# Checks the site through CloudFront before any DNS change.
#   bash infra/test-site.sh d1234abcd.cloudfront.net            # phase 1: the *.cloudfront.net name
#   bash infra/test-site.sh d1234abcd.cloudfront.net --aliases  # phase 2: valleyside.dev + www pinned to CloudFront via --resolve
# Each page is compared byte-for-byte with the committed file at HEAD. Exit code = number of failures.
set -u
CF="${1:?cloudfront domain}"; MODE="${2:-}"
REPO="$(cd "$(dirname "$0")/.." && pwd)"; REF="${REF:-HEAD}"   # REF=main to compare with main
fail=0
ok()  { printf 'PASS %s\n' "$*"; }
bad() { printf 'FAIL %s\n' "$*"; fail=$((fail+1)); }

if [ "$MODE" = "--aliases" ]; then
  # IPv4 only: an IPv6 address would need [brackets] in --resolve, and not every network has IPv6.
  IP="$(getent ahostsv4 "$CF" 2>/dev/null | awk '{print $1; exit}')"
  [ -z "$IP" ] && IP="$(nslookup -type=A "$CF" 2>/dev/null | grep -Eo '([0-9]{1,3}\.){3}[0-9]{1,3}' | tail -1)"
  HOST="valleyside.dev"; RES=(--resolve "valleyside.dev:443:$IP" --resolve "www.valleyside.dev:443:$IP" --resolve "valleyside.dev:80:$IP")
else
  HOST="$CF"; RES=()
fi
BASE="https://$HOST"

# path | file in repo | expected content type
while IFS='|' read -r path file ctype; do
  [ -z "$path" ] && continue
  tmp="$(mktemp)"
  out="$(curl -s "${RES[@]}" -o "$tmp" -w '%{http_code}|%{content_type}' "$BASE$path")"
  code="${out%%|*}"; ct="${out#*|}"
  want="$(git -C "$REPO" show "$REF:$file" | sha256sum | cut -d' ' -f1)"
  got="$(sha256sum < "$tmp" | cut -d' ' -f1)"
  if [ "$code" = 200 ] && [ "$ct" = "$ctype" ] && [ "$want" = "$got" ]; then ok "$path 200 $ct identical"
  else bad "$path code=$code ct=$ct same-bytes=$([ "$want" = "$got" ] && echo yes || echo no)"; fi
  rm -f "$tmp"
done <<'EOF'
/|index.html|text/html; charset=utf-8
/index.html|index.html|text/html; charset=utf-8
/lake-cumberland/|lake-cumberland/index.html|text/html; charset=utf-8
/lake-cumberland/privacy/|lake-cumberland/privacy/index.html|text/html; charset=utf-8
/lake-cumberland/terms/|lake-cumberland/terms/index.html|text/html; charset=utf-8
/support/|support/index.html|text/html; charset=utf-8
/terms/|terms/index.html|text/html; charset=utf-8
/robots.txt|robots.txt|text/plain; charset=utf-8
/privacy/|privacy/index.html|text/html; charset=utf-8
/privacy/index.html|privacy/index.html|text/html; charset=utf-8
/404.html|404.html|text/html; charset=utf-8
/brand/email-logo.png|brand/email-logo.png|image/png
/style.css|style.css|text/css; charset=utf-8
/fonts/InterVariable.woff2|fonts/InterVariable.woff2|font/woff2
/favicon.ico|favicon.ico|image/vnd.microsoft.icon
/favicon.svg|favicon.svg|image/svg+xml
/site.webmanifest|site.webmanifest|application/manifest+json; charset=utf-8
/og-image.png|og-image.png|image/png
/img/lake-800.jpg|img/lake-800.jpg|image/jpeg
EOF

# Redirects, like GitHub Pages
chk_redirect() { # url expected-location
  out="$(curl -s "${RES[@]}" -o /dev/null -w '%{http_code}|%{redirect_url}' "$1")"
  [ "$out" = "301|$2" ] && ok "$1 -> 301 $2" || bad "$1 got $out (want 301|$2)"
}
chk_redirect "$BASE/support" "$BASE/support/"
chk_redirect "$BASE/lake-cumberland/privacy" "$BASE/lake-cumberland/privacy/"
chk_redirect "http://$HOST/" "https://$HOST/"
if [ "$MODE" = "--aliases" ]; then
  chk_redirect "https://www.valleyside.dev/support/?a=1" "https://valleyside.dev/support/?a=1"
fi

# 404 page
tmp="$(mktemp)"
code="$(curl -s "${RES[@]}" -o "$tmp" -w '%{http_code}' "$BASE/no-such-page-$$/")"
if [ "$code" = 404 ] && cmp -s "$tmp" <(git -C "$REPO" show "$REF:404.html"); then ok "missing page -> 404 with 404.html"; else bad "missing page code=$code"; fi
code="$(curl -s "${RES[@]}" -o /dev/null -w '%{http_code}' "$BASE/missing-$$.png")"
[ "$code" = 404 ] && ok "missing file -> 404" || bad "missing file code=$code"
rm -f "$tmp"

# Security headers
hdrs="$(curl -s "${RES[@]}" -D - -o /dev/null "$BASE/" | tr -d '\r')"
for h in 'strict-transport-security: max-age=31536000; includeSubDomains' 'x-content-type-options: nosniff' \
         'x-frame-options: DENY' 'referrer-policy: strict-origin-when-cross-origin' 'content-security-policy: default-src' \
         'permissions-policy:'; do
  grep -qi "^$h" <<<"$hdrs" && ok "header ${h%%:*}" || bad "header missing: $h"
done
grep -qi '^server: AmazonS3\|^x-amz-' <<<"$hdrs" && printf 'NOTE S3 headers visible (harmless)\n'
if curl -V | grep -q HTTP2; then
  proto="$(curl -s "${RES[@]}" --http2 -o /dev/null -w '%{http_version}' "$BASE/")"
  [ "$proto" = 2 ] && ok "HTTP/2" || bad "http_version=$proto"
else
  alt="$(curl -s "${RES[@]}" -D - -o /dev/null "$BASE/" | tr -d '' | grep -i '^alt-svc:' | grep -o 'h3[^,]*' | head -1)"
  printf 'NOTE this curl has no HTTP/2; alt-svc advertises: %s
' "${alt:-nothing}"
fi

printf '%s failure(s)\n' "$fail"
exit "$fail"

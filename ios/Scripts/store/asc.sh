#!/usr/bin/env bash
# Minimal App Store Connect API client: signs a 20-minute JWT with the team key and calls the API.
#
#     bash ios/Scripts/store/asc.sh GET  "/v1/bundleIds?filter%5Bidentifier%5D=com.hcsciences.tinroll"
#     bash ios/Scripts/store/asc.sh POST /v1/bundleIds '{"data": ...}'
#
# Reads the key from ~/.appstoreconnect/private_keys/AuthKey_<ASC_KEY_ID>.p8 and the issuer
# from ~/.appstoreconnect/issuer_id. Nothing secret is printed or written.
set -euo pipefail
METHOD="$1"; PATH_AND_QUERY="$2"; BODY="${3:-}"
KEY_ID="${ASC_KEY_ID:-7PDL8D66CC}"
ISSUER="${ASC_ISSUER_ID:-$(tr -d '[:space:]' < ~/.appstoreconnect/issuer_id)}"
KEY="$HOME/.appstoreconnect/private_keys/AuthKey_${KEY_ID}.p8"

b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
now=$(date +%s)
header=$(printf '{"alg":"ES256","kid":"%s","typ":"JWT"}' "$KEY_ID" | b64url)
payload=$(printf '{"iss":"%s","iat":%d,"exp":%d,"aud":"appstoreconnect-v1"}' "$ISSUER" "$now" $((now + 1200)) | b64url)
# openssl emits a DER ECDSA signature; JWT wants raw r||s (32 bytes each).
der=$(printf '%s.%s' "$header" "$payload" | openssl dgst -sha256 -sign "$KEY" | xxd -p | tr -d '\n')
sig=$(python3 -I - "$der" <<'PY'
import sys, base64
d = bytes.fromhex(sys.argv[1])
assert d[0] == 0x30
i = 2 if d[1] < 0x80 else 2 + (d[1] & 0x7f)
def read_int(i):
    assert d[i] == 0x02
    n = d[i + 1]
    v = d[i + 2:i + 2 + n].lstrip(b"\x00").rjust(32, b"\x00")
    return v, i + 2 + n
r, i = read_int(i)
s, _ = read_int(i)
print(base64.urlsafe_b64encode(r + s).decode().rstrip("="))
PY
)
token="$header.$payload.$sig"
args=(-sSg -X "$METHOD" -H "Authorization: Bearer $token" -H "Content-Type: application/json")
[ -n "$BODY" ] && args+=(--data "$BODY")
curl "${args[@]}" "https://api.appstoreconnect.apple.com${PATH_AND_QUERY}"

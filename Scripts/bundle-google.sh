#!/bin/bash
# Only a dedicated External Desktop client belongs in the staff build.
# User accounts, Google grants and the Personal clients stay on each Mac.
set -euo pipefail
resource="$1/Contents/Resources/GoogleDesktop.json"
if [[ -z "${KADR_GOOGLE_DESKTOP:-}" ]]; then
    if [[ -f "$resource" ]]; then
        mv "$resource" ".build/previous-google-$(date +%s).json"
    fi
    echo "No team client supplied. Building the personal-client edition."
    exit 0
fi
python3 - "$KADR_GOOGLE_DESKTOP" "$resource" "${KADR_GOOGLE_PROJECT:?Specify the External project ID}" <<'PY'
import json, sys, pathlib
source, dest, project = sys.argv[1:]
client = json.loads(pathlib.Path(source).read_bytes()).get('installed', {})
if (not client.get('project_id') or client['project_id'] != project
    or not client.get('client_id', '').endswith('.apps.googleusercontent.com')
    or not client.get('client_secret') or not project.startswith('kadr-')):
    sys.exit('Expected the dedicated Kadr External Desktop OAuth client for this project.')
out = {'installed': {k: client[k] for k in ('client_id','client_secret','project_id')}}
pathlib.Path(dest).write_text(json.dumps(out))
PY

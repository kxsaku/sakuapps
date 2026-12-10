#!/bin/bash
# Wait for the newest sakuapps workflow run to finish; print job results.
T=$(cat /home/saku/.config/sakuvision/github-token); API=https://api.github.com/repos/kxsaku/sakuapps
sleep 20
for i in $(seq 1 90); do
  R=$(curl -s -H "Authorization: Bearer $T" "$API/actions/runs?per_page=1")
  st=$(echo "$R" | python3 -c 'import json,sys;r=json.load(sys.stdin)["workflow_runs"][0];print(r["status"],r["conclusion"],r["id"])')
  set -- $st
  if [ "$1" = completed ]; then
    echo "run $3: $2"
    curl -s -H "Authorization: Bearer $T" "$API/actions/runs/$3/jobs" | python3 -c 'import json,sys
for j in json.load(sys.stdin)["jobs"]:
  print(j["name"], j["conclusion"]); [print("  failed step:", s["name"]) for s in j["steps"] if s["conclusion"]=="failure"]'
    exit 0
  fi
  sleep 20
done
echo timeout

#!/bin/sh
# Makes HAPI's tenants, one per organisation. Run at every start, by docker compose (hapi-tenants) and
# the chart (Job hapi-tenants); what is already there stays as it is.
#
#   create-tenants.sh <HAPI's base URL> <id>:<name> ...
#
# HAPI stores the id with every resource of a tenant, so never give one another id.
set -u
base=$1; shift
deadline=$(( $(date +%s) + 600 ))

for tenant in "$@"; do
  id=${tenant%%:*}; name=${tenant#*:}
  # HAPI answers 400 for a tenant that it doesn't know. The first start takes minutes.
  until code=$(curl -s --max-time 30 -o /dev/null -w '%{http_code}' "$base/$name/Patient?_summary=count"); [ "$code" = 200 ]; do
    if [ "$(date +%s)" -ge "$deadline" ]; then
      echo "ERROR: no tenant $name after 10 minutes. HTTP $code, HAPI's last answer: ${answer:-none}" >&2
      exit 1
    fi
    [ "$code" = 000 ] || answer=$(curl -s --max-time 30 -X POST -H 'Content-Type: application/fhir+json' \
      "$base/DEFAULT/\$partition-management-create-partition" -d "{\"resourceType\":\"Parameters\",\"parameter\":[
        {\"name\":\"id\",\"valueInteger\":$id},{\"name\":\"name\",\"valueCode\":\"$name\"}]}")
    sleep 2
  done
  echo "tenant $name is there"
done

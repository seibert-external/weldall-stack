#!/usr/bin/env bash
# Checks a deployment made with this module. Read-only; prints no secret value.
#
#   - the issuer equals the expected URL, the API answers invalid_token without login,
#   - with an own domain (--issuer other than the run.app URL): HTTP redirects to HTTPS
#     and the run.app URL is closed to the internet (404 or 403),
#   - the log of the latest ready revision shows the proxy ready before the migrations,
#     all migrations applied and the server started, and contains no P1001, P3009,
#     P3018 or "permission denied" (Weldall's own log lines carry no severity, so a
#     severity filter alone does not catch them),
#   - POSTGRES_URL has no password and no secret holds a database URL,
#   - the instance has only the IAM user of weldall-run, postgres and the users passed
#     with --db-user (e.g. the model app's) as database users,
#     and the Data API is disallowed,
#   - optionally the discovery proxy and the audit trail of the grant.
#
# Usage: verify.sh --project PROJECT_ID --region REGION --instance INSTANCE
#                  [--issuer URL] [--proxy-url URL] [--grant-audit] [--db-user NAME ...]
# Needs: gcloud, curl, jq.
set -euo pipefail

usage() {
  echo "Usage: $0 --project PROJECT_ID --region REGION --instance INSTANCE [--issuer URL] [--proxy-url URL] [--grant-audit] [--db-user NAME ...]" >&2
  exit 2
}

project="" region="" instance="" issuer="" proxy_url="" grant_audit=no extra_users=""
service=weldall
while [ $# -gt 0 ]; do
  case "$1" in
    --project) project="${2:-}"; shift 2 ;;
    --region) region="${2:-}"; shift 2 ;;
    --instance) instance="${2:-}"; shift 2 ;;
    --issuer) issuer="${2:-}"; shift 2 ;;
    --proxy-url) proxy_url="${2:-}"; shift 2 ;;
    --grant-audit) grant_audit=yes; shift ;;
    --db-user) extra_users="${extra_users}${2:-}"$'\n'; shift 2 ;;
    *) usage ;;
  esac
done
[ -n "$project" ] && [ -n "$region" ] && [ -n "$instance" ] || usage

failed=0
step() { printf '\n==> %s\n' "$*"; }
fail() { echo "FAIL: $*" >&2; failed=1; }

project_number=$(gcloud projects describe "$project" --format="value(projectNumber)")
service_url="https://${service}-${project_number}.${region}.run.app"
[ -n "$issuer" ] || issuer="$service_url"

# All requests go to the issuer, which is where browsers, the CLI and resource servers
# reach Weldall: the run.app URL, or the own domain in front of it.
step "Issuer (expected: ${issuer})"
got=$(curl -fsS "${issuer}/.well-known/openid-configuration" | jq -r .issuer) || got=""
echo "$got"
[ "$got" = "$issuer" ] || fail "issuer differs"

step "API without login (expected: invalid_token)"
answer=$(curl -sS "${issuer}/api/me/skills") || answer=""
echo "$answer"
case "$answer" in *invalid_token*) ;; *) fail "no invalid_token" ;; esac

if [ "$issuer" != "$service_url" ]; then
  step "HTTP to HTTPS (expected: 301 to ${issuer}/...)"
  redirect=$(curl -sS -o /dev/null -w "%{http_code} %{redirect_url}" "http://${issuer#https://}/.well-known/openid-configuration") || redirect=""
  echo "$redirect"
  # The load balancer names the port explicitly (https://HOST:443/...); both forms are fine.
  case "$redirect" in
    "301 ${issuer}/.well-known/openid-configuration" | "301 ${issuer}:443/.well-known/openid-configuration") ;;
    *) fail "no redirect from HTTP to HTTPS" ;;
  esac

  step "run.app URL from the internet (expected: 404 or 403)"
  code=$(curl -sS -o /dev/null -w "%{http_code}" "${service_url}/.well-known/openid-configuration") || code=""
  echo "$code"
  case "$code" in 404 | 403) ;; *) fail "the run.app URL is reachable from the internet" ;; esac
fi

service_json=$(gcloud run services describe "$service" --project "$project" --region "$region" --format=json)
revision=$(printf '%s' "$service_json" | jq -r .status.latestReadyRevisionName)
echo
echo "latest ready revision: ${revision}"

step "Log of ${revision} (time order)"
filter="resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${service}\" AND resource.labels.revision_name=\"${revision}\""
log=$(gcloud logging read "$filter" --project "$project" --order=asc --limit 1000 --freshness=7d \
  --format="value(timestamp,severity,labels.container_name,textPayload,jsonPayload.message)")
printf '%s\n' "$log" | grep -E "ready for new connections|migrations found|Applying migration|successfully applied|No pending|Deployment initialization|server initialized|P1001|P3009|P3018|[Pp]ermission denied" || true

# Here-strings: with pipefail, a pipe into a grep that stops early counts as "no match".
first_ts() { grep -m1 -F "$1" <<< "$log" | cut -f1 || true; }
proxy_ready=$(first_ts "ready for new connections")
migrations=$(first_ts "migrations found")
[ -n "$proxy_ready" ] || fail "no 'ready for new connections' from the proxy"
[ -n "$migrations" ] || fail "no 'migrations found'"
if [ -n "$proxy_ready" ] && [ -n "$migrations" ]; then
  # RFC 3339 timestamps in UTC compare correctly as strings.
  if [[ "$proxy_ready" < "$migrations" ]]; then
    echo "order OK: proxy ready ${proxy_ready} < migrations found ${migrations}"
  else
    fail "migrations started (${migrations}) before the proxy was ready (${proxy_ready})"
  fi
fi
case "$log" in
  *"All migrations have been successfully applied."* | *"No pending migrations to apply."*) ;;
  *) fail "neither 'All migrations have been successfully applied.' nor 'No pending migrations to apply.'" ;;
esac
case "$log" in *"Weldall server initialized"*) ;; *) fail "no 'Weldall server initialized'" ;; esac
# A query of its own: the log above holds only the first 1000 entries.
pattern='"(?i)P1001|P3009|P3018|permission denied"'
db_errors=$(gcloud logging read "${filter} AND (textPayload=~${pattern} OR jsonPayload.message=~${pattern})" \
  --project "$project" --order=asc --limit 1 --format="value(timestamp)")
if [ -n "$db_errors" ]; then
  fail "database error (P1001, P3009, P3018 or permission denied) in the log of ${revision} at ${db_errors}"
fi

step "Log entries with severity ERROR or higher in ${revision} (expected: none)"
errors=$(gcloud logging read "${filter} AND severity>=ERROR" --project "$project" --order=asc --limit 50 --freshness=7d \
  --format="value(timestamp,labels.container_name,textPayload,jsonPayload.message)")
if [ -n "$errors" ]; then
  printf '%s\n' "$errors"
  fail "error entries in the log of ${revision}"
fi

step "POSTGRES_URL without password, no database URL secret"
pg_url=$(printf '%s' "$service_json" | jq -r '.spec.template.spec.containers[] | select(.name == "weldall") | .env[] | select(.name == "POSTGRES_URL") | .value // "<from secret>"')
echo "$pg_url"
# user@host without ":password" in the authority part.
[[ "$pg_url" =~ ^postgresql://[^:@/]+@127\.0\.0\.1:5432/ ]] || fail "POSTGRES_URL is not a plain variable without password"
secrets=$(gcloud secrets list --project "$project" --format="value(name.basename())")
url_secrets=$(grep -iE "postgres|database|db-url" <<< "$secrets" || true)
[ -z "$url_secrets" ] || fail "secret(s) that look like a database URL: ${url_secrets}"

expected_users=$(printf 'postgres\nweldall-run@%s.iam\n%s' "$project" "$extra_users" | grep -v '^$' | sort | tr '\n' ' ')
step "Database users (expected: ${expected_users})"
db_users=$(gcloud sql users list --project "$project" --instance "$instance" --format="value(name,type)")
printf '%s\n' "$db_users"
names=$(printf '%s\n' "$db_users" | cut -f1 | sort | tr '\n' ' ')
[ "$names" = "$expected_users" ] || fail "unexpected database users: ${names}"

step "Data API (expected: DISALLOW_DATA_API)"
data_api=$(gcloud sql instances describe "$instance" --project "$project" --format="value(settings.dataApiAccess)")
echo "${data_api:-<unset>}"
case "$data_api" in DISALLOW_DATA_API | "") ;; *) fail "Data API is allowed" ;; esac

if [ -n "$proxy_url" ]; then
  step "Discovery proxy ${proxy_url}"
  for path in /.well-known/oauth-authorization-server /api/oauth/jwks; do
    direct=$(curl -fsS "${issuer}${path}") || direct=""
    proxied=$(curl -fsS "${proxy_url}${path}") || proxied=""
    if [ -n "$direct" ] && [ "$direct" = "$proxied" ]; then
      echo "${path}: identical"
    else
      fail "${path} differs between Weldall and the proxy"
    fi
  done
  code=$(curl -s -o /dev/null -w "%{http_code}" "${proxy_url}/.well-known/openid-configuration")
  echo "GET /.well-known/openid-configuration: ${code} (expected 404)"
  [ "$code" = 404 ] || fail "proxy does not block other paths"
  code=$(curl -s -o /dev/null -w "%{http_code}" -X POST "${proxy_url}/api/oauth/jwks")
  echo "POST /api/oauth/jwks: ${code} (expected 405)"
  [ "$code" = 405 ] || fail "proxy does not block other methods"
fi

if [ "$grant_audit" = yes ]; then
  # Audit logs belong to the project and outlive a deleted instance of the same name,
  # so only entries since the creation of the current instance count. Without login
  # entries, which would repeat with every Weldall start.
  created=$(gcloud sql instances describe "$instance" --project "$project" --format="value(createTime)")
  step "Audit trail of the grant (Data Access logs since ${created})"
  audit=$(gcloud logging read \
    "logName=\"projects/${project}/logs/cloudaudit.googleapis.com%2Fdata_access\" AND protoPayload.serviceName=\"cloudsql.googleapis.com\" AND protoPayload.resourceName:\"instances/${instance}\" AND timestamp>=\"${created}\" AND NOT protoPayload.methodName=\"cloudsql.instances.login\"" \
    --project "$project" --order=asc --limit 100 --freshness=30d \
    --format="value(timestamp,protoPayload.authenticationInfo.principalEmail,protoPayload.methodName)")
  printf '%s\n' "$audit"
  grep -qi "executesql" <<< "$audit" || fail "no ExecuteSql entry since the instance was created"
  step "Database logins of the Weldall service account since ${created} (count)"
  logins=$(gcloud logging read \
    "logName=\"projects/${project}/logs/cloudaudit.googleapis.com%2Fdata_access\" AND protoPayload.methodName=\"cloudsql.instances.login\" AND protoPayload.resourceName:\"instances/${instance}\" AND timestamp>=\"${created}\" AND protoPayload.authenticationInfo.principalEmail:\"weldall-run@\"" \
    --project "$project" --limit 1000 --freshness=30d --format="value(timestamp)" | wc -l | tr -d ' ')
  echo "$logins"
fi

echo
if [ "$failed" -ne 0 ]; then
  echo "Verification FAILED" >&2
  exit 1
fi
echo "Verification passed"

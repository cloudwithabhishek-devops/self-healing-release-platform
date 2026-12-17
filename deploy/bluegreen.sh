#!/usr/bin/env bash
# SHRP blue/green deploy
# Usage: bluegreen.sh prepare <RELEASE> | cutover | verify | rollback | finalize
set -euo pipefail

REGION="${AWS_REGION:-eu-north-1}"
BUCKET="${BUCKET:-shrp-artifacts-470339927772}"
ALB_NAME="shrp-alb"
PARAM="/shrp/release"
STATE_FILE="${STATE_FILE:-deploy/.state}"
BAKE_SECONDS="${BAKE_SECONDS:-120}"
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-600}"
ALARMS="${ALARMS:-shrp-alb-5xx shrp-target-5xx}"

log() { echo "[$(date +%H:%M:%S)] $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

alb_arn() { aws elbv2 describe-load-balancers --names "$ALB_NAME" --region "$REGION" --query 'LoadBalancers[0].LoadBalancerArn' --output text; }
alb_dns() { aws elbv2 describe-load-balancers --names "$ALB_NAME" --region "$REGION" --query 'LoadBalancers[0].DNSName' --output text; }
listener_arn() { aws elbv2 describe-listeners --load-balancer-arn "$(alb_arn)" --region "$REGION" --query "Listeners[?Port==\`$1\`].ListenerArn" --output text; }
listener_tg() { aws elbv2 describe-listeners --listener-arns "$(listener_arn "$1")" --region "$REGION" --query 'Listeners[0].DefaultActions[0].TargetGroupArn' --output text; }
tg_arn() { aws elbv2 describe-target-groups --names "shrp-tg-$1" --region "$REGION" --query 'TargetGroups[0].TargetGroupArn' --output text; }
healthy_count() { aws elbv2 describe-target-health --target-group-arn "$(tg_arn "$1")" --region "$REGION" --query "length(TargetHealthDescriptions[?TargetHealth.State=='healthy'])" --output text; }
desired() { aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "shrp-asg-$1" --region "$REGION" --query 'AutoScalingGroups[0].DesiredCapacity' --output text; }
alarms_firing() {
  aws cloudwatch describe-alarms --alarm-names $ALARMS --state-value ALARM --region "$REGION" \
    --query 'MetricAlarms[].AlarmName' --output text
}

point() { # point <port> <color>
  aws elbv2 modify-listener --listener-arn "$(listener_arn "$1")" --region "$REGION" \
    --default-actions Type=forward,TargetGroupArn="$(tg_arn "$2")" >/dev/null
  log "Listener :$1 -> shrp-tg-$2"
}
scale() { # scale <color> <count>
  aws autoscaling update-auto-scaling-group --auto-scaling-group-name "shrp-asg-$1" \
    --min-size "$2" --desired-capacity "$2" --region "$REGION"
  log "shrp-asg-$1 -> $2 instance(s)"
}
set_release() {
  aws ssm put-parameter --name "$PARAM" --value "$1" --type String --overwrite --region "$REGION" >/dev/null
  log "$PARAM = $1"
}
load_state() { [ -f "$STATE_FILE" ] || die "No state file. Run prepare first."; source "$STATE_FILE"; }

fail_prepare() {
  echo "PREPARE FAILED: $*" >&2
  scale "$IDLE" 0
  set_release "$PREV_RELEASE"
  exit 1
}

prepare() {
  RELEASE="${1:?Give a RELEASE, e.g. 1.0.1-build-3}"
  APP_VERSION="${RELEASE%%-build-*}"

  if [[ "$(listener_tg 80)" == *"/shrp-tg-blue/"* ]]; then LIVE=blue; IDLE=green; else LIVE=green; IDLE=blue; fi
  log "LIVE=$LIVE  IDLE=$IDLE  RELEASE=$RELEASE"

  [ "$(desired "$IDLE")" = "0" ] || die "Idle ASG shrp-asg-$IDLE is not empty. Scale it to 0 first."
  aws s3 ls "s3://$BUCKET/releases/$RELEASE/ROOT.war" --region "$REGION" >/dev/null \
    || die "Artifact not found: s3://$BUCKET/releases/$RELEASE/ROOT.war"

  PREV_RELEASE=$(aws ssm get-parameter --name "$PARAM" --region "$REGION" --query Parameter.Value --output text)
  mkdir -p "$(dirname "$STATE_FILE")"
  printf 'LIVE=%s\nIDLE=%s\nRELEASE=%s\nPREV_RELEASE=%s\n' "$LIVE" "$IDLE" "$RELEASE" "$PREV_RELEASE" > "$STATE_FILE"

  set_release "$RELEASE"
  point 8081 "$IDLE"
  scale "$IDLE" 1

  local waited=0
  until [ "$(healthy_count "$IDLE")" -ge 1 ]; do
    [ "$waited" -ge "$HEALTH_TIMEOUT" ] && fail_prepare "No healthy target in shrp-tg-$IDLE after ${HEALTH_TIMEOUT}s"
    sleep 15; waited=$((waited + 15))
    log "Waiting for healthy target in shrp-tg-$IDLE (${waited}s)"
  done

  local dns body
  dns=$(alb_dns)
  curl -sf --max-time 5 "http://$dns:8081/health" >/dev/null || fail_prepare "/health failed on :8081"
  body=$(curl -sf --max-time 5 "http://$dns:8081/version") || fail_prepare "/version failed on :8081"
  [[ "$body" == *"\"version\":\"$APP_VERSION\""* ]] || fail_prepare "Expected version $APP_VERSION, got: $body"
  log "Smoke test passed on :8081 ($body)"
}

cutover() {
  load_state
  point 80 "$IDLE"
  point 8081 "$LIVE"
  log "CUTOVER DONE: users now on $IDLE ($RELEASE)"
}

verify() {
  load_state
  local dns end firing
  dns=$(alb_dns)
  end=$(( $(date +%s) + BAKE_SECONDS ))
  log "Baking for ${BAKE_SECONDS}s (watching alarms: $ALARMS)"
  while [ "$(date +%s)" -lt "$end" ]; do
    curl -sf --max-time 5 "http://$dns/health" >/dev/null || die "/health failed on :80 during bake"
    [ "$(healthy_count "$IDLE")" -ge 1 ] || die "No healthy targets in shrp-tg-$IDLE during bake"
    firing=$(alarms_firing)
    [ -z "$firing" ] || die "CloudWatch alarm firing during bake: $firing"
    sleep 10
  done
  log "Bake passed (no alarms firing)"
}

rollback() {
  load_state
  point 80 "$LIVE"
  point 8081 "$IDLE"
  scale "$IDLE" 0
  set_release "$PREV_RELEASE"
  log "ROLLED BACK: users back on $LIVE ($PREV_RELEASE)"
}

finalize() {
  load_state
  scale "$LIVE" 0
  log "DONE: $IDLE is live with $RELEASE; $LIVE scaled to 0"
}

case "${1:-}" in
  prepare)  prepare "${2:-}" ;;
  cutover)  cutover ;;
  verify)   verify ;;
  rollback) rollback ;;
  finalize) finalize ;;
  *) die "Usage: $0 prepare <RELEASE> | cutover | verify | rollback | finalize" ;;
esac
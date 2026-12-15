#!/usr/bin/env bash
# DEV only: build the encoder image, push it with a dev- tag, and create or update
# MINDSPEAK_VIDEO_ENCODER_DEV, its execution role, and the dev worker key's invoke
# permission. Never touches MINDSPEAK_VIDEO_ENCODER or any RELEASE resource.
#
#   ./scripts/dev-build-push.sh          # build + push + create/update (default: up)
#   ./scripts/dev-build-push.sh down     # remove what "up" created (image tags stay in ECR)
set -euo pipefail

REGION="ap-northeast-2"
ECR_REPOSITORY="mindspeak/video-encoder"
IMAGE_TAG="dev-$(git -C "$(dirname "$0")/.." rev-parse --short=12 HEAD)"
FUNCTION_NAME="MINDSPEAK_VIDEO_ENCODER_DEV"
ROLE_NAME="MINDSPEAK_VIDEO_ENCODER_DEV-role"
ENV_SOURCE_FUNCTION="MINDSPEAK_VIDEO_ENCODER"   # read-only: CLIENT_ID, CLIENT_SECRET, DEV_SERVER_URL_PREFIX
DEV_WORKER_USER="Analysis-CI-CD"
DEV_WORKER_POLICY_NAME="mindspeak-video-encoder-dev-invoke"
BUCKET="ol-mindspeak"

case "${FUNCTION_NAME}" in *_DEV) ;; *) echo "FUNCTION_NAME must end with _DEV" >&2; exit 1 ;; esac

aws() { command aws --region "${REGION}" "$@"; }
ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
REGISTRY="${ACCOUNT_ID}.dkr.ecr.${REGION}.amazonaws.com"
IMAGE_URI="${REGISTRY}/${ECR_REPOSITORY}:${IMAGE_TAG}"
FUNCTION_ARN="arn:aws:lambda:${REGION}:${ACCOUNT_ID}:function:${FUNCTION_NAME}"
ROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/${ROLE_NAME}"

down() {
  aws lambda delete-function --function-name "${FUNCTION_NAME}" 2>/dev/null && echo "deleted ${FUNCTION_NAME}" || true
  aws iam delete-user-policy --user-name "${DEV_WORKER_USER}" --policy-name "${DEV_WORKER_POLICY_NAME}" 2>/dev/null && echo "deleted ${DEV_WORKER_USER}/${DEV_WORKER_POLICY_NAME}" || true
  aws iam delete-role-policy --role-name "${ROLE_NAME}" --policy-name "${ROLE_NAME}" 2>/dev/null || true
  aws iam delete-role --role-name "${ROLE_NAME}" 2>/dev/null && echo "deleted ${ROLE_NAME}" || true
}

up() {
  cd "$(dirname "$0")/.."
  echo "== build + push ${IMAGE_URI}"
  aws ecr get-login-password | docker login --username AWS --password-stdin "${REGISTRY}"
  docker buildx build --no-cache --platform linux/arm64 -t "${IMAGE_URI}" . --push --provenance=false

  echo "== role ${ROLE_NAME}"
  if ! aws iam get-role --role-name "${ROLE_NAME}" >/dev/null 2>&1; then
    aws iam create-role --role-name "${ROLE_NAME}" --assume-role-policy-document \
      '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"lambda.amazonaws.com"},"Action":"sts:AssumeRole"}]}' >/dev/null
    sleep 10   # IAM propagation before the role can be passed to Lambda
  fi
  aws iam put-role-policy --role-name "${ROLE_NAME}" --policy-name "${ROLE_NAME}" --policy-document "$(cat <<EOF
{"Version":"2012-10-17","Statement":[
 {"Effect":"Allow","Action":"logs:CreateLogGroup","Resource":"arn:aws:logs:${REGION}:${ACCOUNT_ID}:*"},
 {"Effect":"Allow","Action":["logs:CreateLogStream","logs:PutLogEvents"],"Resource":"arn:aws:logs:${REGION}:${ACCOUNT_ID}:log-group:/aws/lambda/${FUNCTION_NAME}:*"},
 {"Effect":"Allow","Action":["s3:GetObject","s3:PutObject"],"Resource":"arn:aws:s3:::${BUCKET}/source/*"}
]}
EOF
)"

  echo "== environment (values copied from ${ENV_SOURCE_FUNCTION}, not printed)"
  env_file="$(mktemp)"; trap 'rm -f "${env_file}"' EXIT
  aws lambda get-function-configuration --function-name "${ENV_SOURCE_FUNCTION}" --query Environment.Variables --output json \
    | jq '{Variables: {CLIENT_ID: .CLIENT_ID, CLIENT_SECRET: .CLIENT_SECRET, SERVER_URL_PREFIX: .DEV_SERVER_URL_PREFIX}}' > "${env_file}"
  jq -e '.Variables | to_entries | all(.value != null and .value != "")' "${env_file}" >/dev/null \
    || { echo "missing env value in ${ENV_SOURCE_FUNCTION}" >&2; exit 1; }

  echo "== function ${FUNCTION_NAME}"
  if aws lambda get-function --function-name "${FUNCTION_NAME}" >/dev/null 2>&1; then
    aws lambda update-function-code --function-name "${FUNCTION_NAME}" --image-uri "${IMAGE_URI}" >/dev/null
    aws lambda wait function-updated-v2 --function-name "${FUNCTION_NAME}"
    aws lambda update-function-configuration --function-name "${FUNCTION_NAME}" --role "${ROLE_ARN}" \
      --environment "file://${env_file}" >/dev/null
  else
    for attempt in 1 2 3 4 5 6; do
      if aws lambda create-function --function-name "${FUNCTION_NAME}" --package-type Image \
          --code "ImageUri=${IMAGE_URI}" --role "${ROLE_ARN}" --architectures arm64 \
          --timeout 900 --memory-size 1024 --environment "file://${env_file}" >/dev/null; then
        break
      fi
      [ "${attempt}" = 6 ] && exit 1
      echo "create-function failed (role propagation?), retrying in 10s"; sleep 10
    done
  fi
  aws lambda wait function-updated-v2 --function-name "${FUNCTION_NAME}"

  echo "== dev worker invoke permission (${DEV_WORKER_USER} inline policy, ${FUNCTION_NAME} only)"
  aws iam put-user-policy --user-name "${DEV_WORKER_USER}" --policy-name "${DEV_WORKER_POLICY_NAME}" --policy-document \
    "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Action\":\"lambda:InvokeFunction\",\"Resource\":\"${FUNCTION_ARN}\"}]}"

  aws lambda get-function-configuration --function-name "${FUNCTION_NAME}" \
    --query '{name:FunctionName,image:CodeSha256,state:State,lastUpdate:LastUpdateStatus,role:Role,env:keys(Environment.Variables)}' --output json
  echo "image ${IMAGE_URI}"
}

case "${1:-up}" in
  up) up ;;
  down) down ;;
  *) echo "usage: $0 [up|down]" >&2; exit 2 ;;
esac

#!/usr/bin/env bash
# Deploy a container image to an ECS Fargate service.
#
# Registers a new task definition revision from ecs/task-definition.json
# with the given image, updates the service, and waits for stability.
# Prints the previous task definition ARN so callers can roll back with
# scripts/rollback.sh --task-definition <previous-arn>.
#
# Usage:
#   ./scripts/deploy.sh --cluster <cluster> --service <service> --image <image-uri> [options]
#
# Author: J Siva Jegathesan — https://sivasiva1997.github.io

set -euo pipefail

REGION="${AWS_REGION:-ap-south-1}"
CLUSTER=""
SERVICE=""
IMAGE=""
TASK_DEF_FILE="ecs/task-definition.json"

usage() {
    cat <<'EOF'
Usage:
  deploy.sh --cluster <cluster> --service <service> --image <image-uri> [options]

Options:
  --cluster <name>         ECS cluster name (required)
  --service <name>         ECS service name (required)
  --image <image-uri>      Full ECR image URI to deploy (required)
  --region <region>        AWS region (default: $AWS_REGION or ap-south-1)
  --task-def-file <path>   Task definition JSON (default: ecs/task-definition.json)
  -h, --help               Show this help and exit

Example:
  ./scripts/deploy.sh \
    --cluster my-app-cluster \
    --service my-app-service \
    --image 111122223333.dkr.ecr.ap-south-1.amazonaws.com/my-app:42-abc1234
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --cluster)
            CLUSTER="${2:?--cluster requires a value}"
            shift 2
            ;;
        --service)
            SERVICE="${2:?--service requires a value}"
            shift 2
            ;;
        --image)
            IMAGE="${2:?--image requires a value}"
            shift 2
            ;;
        --region)
            REGION="${2:?--region requires a value}"
            shift 2
            ;;
        --task-def-file)
            TASK_DEF_FILE="${2:?--task-def-file requires a value}"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ -z "$CLUSTER" || -z "$SERVICE" || -z "$IMAGE" ]]; then
    echo "Error: --cluster, --service and --image are required." >&2
    usage >&2
    exit 2
fi

for cmd in aws jq; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "Error: $cmd not found in PATH." >&2
        exit 1
    fi
done

if [[ ! -f "$TASK_DEF_FILE" ]]; then
    echo "Error: task definition file not found: $TASK_DEF_FILE" >&2
    exit 1
fi

PREVIOUS="$(aws ecs describe-services \
    --region "$REGION" \
    --cluster "$CLUSTER" \
    --services "$SERVICE" \
    --query 'services[0].taskDefinition' \
    --output text)"
echo "Previous task definition: $PREVIOUS"

TMP_TASK_DEF="$(mktemp)"
trap 'rm -f "$TMP_TASK_DEF"' EXIT

jq --arg IMAGE "$IMAGE" \
    '.containerDefinitions[0].image = $IMAGE' \
    "$TASK_DEF_FILE" > "$TMP_TASK_DEF"

NEW_TASK_DEF="$(aws ecs register-task-definition \
    --region "$REGION" \
    --cli-input-json "file://$TMP_TASK_DEF" \
    --query 'taskDefinition.taskDefinitionArn' \
    --output text)"
echo "Registered new task definition: $NEW_TASK_DEF"

aws ecs update-service \
    --region "$REGION" \
    --cluster "$CLUSTER" \
    --service "$SERVICE" \
    --task-definition "$NEW_TASK_DEF" \
    --force-new-deployment \
    --query 'service.{service:serviceName,taskDefinition:taskDefinition,status:status}' \
    --output table

echo "Waiting for service to stabilise..."
aws ecs wait services-stable \
    --region "$REGION" \
    --cluster "$CLUSTER" \
    --services "$SERVICE"

echo "Deploy complete. Service '$SERVICE' is stable on $NEW_TASK_DEF."
echo "To roll back: ./scripts/rollback.sh --region $REGION --cluster $CLUSTER --service $SERVICE --task-definition $PREVIOUS"

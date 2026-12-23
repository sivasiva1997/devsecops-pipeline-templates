#!/usr/bin/env bash
# Roll an ECS Fargate service back to a previous task definition revision.
#
# Usage:
#   ./scripts/rollback.sh --cluster <cluster> --service <service> [options]
#   ./scripts/rollback.sh <cluster> <service> [region]
#
# If --task-definition is not given, the script finds the revision
# immediately before the one currently running on the service
# (same family, revision - 1) and redeploys that.
#
# Author: J Siva Jegathesan — https://sivasiva1997.github.io

set -euo pipefail

REGION="${AWS_REGION:-ap-south-1}"
CLUSTER=""
SERVICE=""
TASK_DEFINITION=""

usage() {
    cat <<'EOF'
Usage:
  rollback.sh --cluster <cluster> --service <service> [options]
  rollback.sh <cluster> <service> [region]

Options:
  --cluster <name>          ECS cluster name (required)
  --service <name>          ECS service name (required)
  --region <region>         AWS region (default: $AWS_REGION or ap-south-1)
  --task-definition <arn>   Exact task definition ARN/revision to roll back to.
                            If omitted, the previous revision of the currently
                            running task definition family is used.
  -h, --help                Show this help and exit

Examples:
  ./scripts/rollback.sh --cluster my-app-cluster --service my-app-service
  ./scripts/rollback.sh --cluster my-app-cluster --service my-app-service \
      --task-definition arn:aws:ecs:ap-south-1:111122223333:task-definition/my-app:42
  ./scripts/rollback.sh my-app-cluster my-app-service ap-south-1
EOF
}

# --- Argument parsing -------------------------------------------------------
POSITIONAL=()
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
        --region)
            REGION="${2:?--region requires a value}"
            shift 2
            ;;
        --task-definition)
            TASK_DEFINITION="${2:?--task-definition requires a value}"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        --)
            shift
            POSITIONAL+=("$@")
            break
            ;;
        -*)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
        *)
            POSITIONAL+=("$1")
            shift
            ;;
    esac
done

# Positional fallback: <cluster> <service> [region]
if [[ -z "$CLUSTER" && ${#POSITIONAL[@]} -ge 1 ]]; then
    CLUSTER="${POSITIONAL[0]}"
fi
if [[ -z "$SERVICE" && ${#POSITIONAL[@]} -ge 2 ]]; then
    SERVICE="${POSITIONAL[1]}"
fi
if [[ ${#POSITIONAL[@]} -ge 3 ]]; then
    REGION="${POSITIONAL[2]}"
fi

if [[ -z "$CLUSTER" || -z "$SERVICE" ]]; then
    echo "Error: --cluster and --service are required." >&2
    usage >&2
    exit 2
fi

if ! command -v aws >/dev/null 2>&1; then
    echo "Error: aws CLI not found in PATH." >&2
    exit 1
fi

# --- Determine target revision ---------------------------------------------
if [[ -z "$TASK_DEFINITION" ]]; then
    echo "No --task-definition given; finding previous revision..."

    CURRENT="$(aws ecs describe-services \
        --region "$REGION" \
        --cluster "$CLUSTER" \
        --services "$SERVICE" \
        --query 'services[0].taskDefinition' \
        --output text)"

    if [[ -z "$CURRENT" || "$CURRENT" == "None" ]]; then
        echo "Error: could not determine current task definition for service '$SERVICE'." >&2
        exit 1
    fi
    echo "Currently running: $CURRENT"

    # ARN shape: arn:aws:ecs:<region>:<account>:task-definition/<family>:<revision>
    FAMILY_REVISION="${CURRENT##*/}"          # <family>:<revision>
    FAMILY="${FAMILY_REVISION%:*}"
    REVISION="${FAMILY_REVISION##*:}"

    if ! [[ "$REVISION" =~ ^[0-9]+$ ]]; then
        echo "Error: could not parse revision from '$CURRENT'." >&2
        exit 1
    fi
    if [[ "$REVISION" -le 1 ]]; then
        echo "Error: revision $REVISION has no previous revision to roll back to." >&2
        exit 1
    fi

    PREVIOUS_REVISION=$((REVISION - 1))
    TASK_DEFINITION="${FAMILY}:${PREVIOUS_REVISION}"
    echo "Rolling back to previous revision: $TASK_DEFINITION"
else
    echo "Rolling back to specified task definition: $TASK_DEFINITION"
fi

# --- Update service and wait ------------------------------------------------
echo "Updating service '$SERVICE' in cluster '$CLUSTER' (region: $REGION)..."
aws ecs update-service \
    --region "$REGION" \
    --cluster "$CLUSTER" \
    --service "$SERVICE" \
    --task-definition "$TASK_DEFINITION" \
    --force-new-deployment \
    --query 'service.{service:serviceName,taskDefinition:taskDefinition,status:status}' \
    --output table

echo "Waiting for service to stabilise (this can take a few minutes)..."
aws ecs wait services-stable \
    --region "$REGION" \
    --cluster "$CLUSTER" \
    --services "$SERVICE"

echo "Rollback complete. Service '$SERVICE' is stable on $TASK_DEFINITION."

#!/usr/bin/env bash
set -euo pipefail

if [ -z "${SESSION_ID:-}" ]; then
  echo "ERROR: SESSION_ID environment variable is required." >&2
  exit 2
fi

AWS_REGION="${AWS_REGION:-ap-southeast-2}"
LEFTOVERS=0

echo "============================================================"
echo "LiveOps Sandbox AWS Teardown Inventory Check"
echo "Region: ${AWS_REGION} | SessionId: ${SESSION_ID}"
echo "============================================================"

# 1. Tag-based check across supported AWS services (ignoring non-billable PendingDeletion / INACTIVE / already-deleted tag cache entries)
TAGGED=$(aws resourcegroupstaggingapi get-resources \
  --region "${AWS_REGION}" \
  --tag-filters "Key=SessionId,Values=${SESSION_ID}" \
  --query 'ResourceTagMappingList[].ResourceARN' \
  --output text || true)

ACTIVE_TAGGED=""
if [ -n "${TAGGED}" ] && [ "${TAGGED}" != "None" ]; then
  for arn in ${TAGGED}; do
    case "${arn}" in
      arn:aws:kms:*:key/*)
        KMS_STATE=$(aws kms describe-key --region "${AWS_REGION}" --key-id "${arn}" --query 'KeyMetadata.KeyState' --output text 2>/dev/null || echo "UNKNOWN")
        if [ "${KMS_STATE}" = "PendingDeletion" ]; then
          echo "OK [Tags/KMS]: ${arn} is PendingDeletion (non-billable mandatory wait)"
          continue
        fi
        ;;
      arn:aws:ecs:*:task-definition/*)
        TASK_STATUS=$(aws ecs describe-task-definition --region "${AWS_REGION}" --task-definition "${arn}" --query 'taskDefinition.status' --output text 2>/dev/null || echo "UNKNOWN")
        if [ "${TASK_STATUS}" = "INACTIVE" ] || [ "${TASK_STATUS}" = "DELETE_IN_PROGRESS" ]; then
          echo "OK [Tags/ECS]: ${arn} is ${TASK_STATUS} (non-billable deregistered revision)"
          continue
        fi
        ;;
      arn:aws:cognito-idp:*:userpool/*)
        POOL_ID="${arn##*/}"
        if ! aws cognito-idp describe-user-pool --region "${AWS_REGION}" --user-pool-id "${POOL_ID}" >/dev/null 2>&1; then
          echo "OK [Tags/Cognito]: ${arn} is already deleted (stale tag index)"
          continue
        fi
        ;;
      arn:aws:ecs:*:cluster/*)
        CLUSTER_STATUS=$(aws ecs describe-clusters --region "${AWS_REGION}" --clusters "${arn}" --query 'clusters[0].status' --output text 2>/dev/null || echo "MISSING")
        if [ "${CLUSTER_STATUS}" = "INACTIVE" ] || [ "${CLUSTER_STATUS}" = "None" ] || [ "${CLUSTER_STATUS}" = "MISSING" ]; then
          echo "OK [Tags/ECS]: ${arn} is ${CLUSTER_STATUS} (deleted cluster, non-billable)"
          continue
        fi
        ;;
      arn:aws:ec2:*:security-group/*)
        SG_ID="${arn##*/}"
        if ! aws ec2 describe-security-groups --region "${AWS_REGION}" --group-ids "${SG_ID}" >/dev/null 2>&1; then
          echo "OK [Tags/EC2]: ${arn} is already deleted (stale tag index)"
          continue
        fi
        ;;
    esac
    ACTIVE_TAGGED="${ACTIVE_TAGGED}${ACTIVE_TAGGED:+ }${arn}"
  done
fi

if [ -n "${ACTIVE_TAGGED}" ]; then
  echo "LEFTOVER [Tags]: ${ACTIVE_TAGGED}"
  LEFTOVERS=$((LEFTOVERS + 1))
else
  echo "OK [Tags]: 0 active resources tagged with SessionId=${SESSION_ID}"
fi

# 2. Running ECS tasks
CLUSTER_NAME="liveops-k6-${SESSION_ID}"
RUNNING_TASKS=$(aws ecs list-tasks \
  --region "${AWS_REGION}" \
  --cluster "${CLUSTER_NAME}" \
  --desired-status RUNNING \
  --query 'taskArns' \
  --output text 2>/dev/null || true)

if [ -n "${RUNNING_TASKS}" ] && [ "${RUNNING_TASKS}" != "None" ]; then
  echo "LEFTOVER [ECS Tasks]: ${RUNNING_TASKS}"
  LEFTOVERS=$((LEFTOVERS + 1))
else
  echo "OK [ECS Tasks]: 0 running tasks for ${CLUSTER_NAME}"
fi

# 3. Lambda functions
LAMBDAS=$(aws lambda list-functions \
  --region "${AWS_REGION}" \
  --query "Functions[?contains(FunctionName, '${SESSION_ID}') && starts_with(FunctionName, 'liveops-')].FunctionName" \
  --output text || true)

if [ -n "${LAMBDAS}" ] && [ "${LAMBDAS}" != "None" ]; then
  echo "LEFTOVER [Lambda]: ${LAMBDAS}"
  LEFTOVERS=$((LEFTOVERS + 1))
else
  echo "OK [Lambda]: 0 liveops-* functions for ${SESSION_ID}"
fi

# 4. API Gateway v2 HTTP APIs
APIS=$(aws apigatewayv2 get-apis \
  --region "${AWS_REGION}" \
  --query "Items[?contains(Name, '${SESSION_ID}') && starts_with(Name, 'liveops-')].ApiId" \
  --output text || true)

if [ -n "${APIS}" ] && [ "${APIS}" != "None" ]; then
  echo "LEFTOVER [API Gateway]: ${APIS}"
  LEFTOVERS=$((LEFTOVERS + 1))
else
  echo "OK [API Gateway]: 0 liveops-* HTTP APIs for ${SESSION_ID}"
fi

# 5. ECR repositories
REPOS=$(aws ecr describe-repositories \
  --region "${AWS_REGION}" \
  --query "repositories[?contains(repositoryName, '${SESSION_ID}') && starts_with(repositoryName, 'liveops-')].repositoryName" \
  --output text 2>/dev/null || true)

if [ -n "${REPOS}" ] && [ "${REPOS}" != "None" ]; then
  echo "LEFTOVER [ECR]: ${REPOS}"
  LEFTOVERS=$((LEFTOVERS + 1))
else
  echo "OK [ECR]: 0 liveops-* repositories for ${SESSION_ID}"
fi

# 6. DynamoDB tables
TABLES=$(aws dynamodb list-tables \
  --region "${AWS_REGION}" \
  --query "TableNames[?contains(@, '${SESSION_ID}') && starts_with(@, 'liveops-')]" \
  --output text || true)

if [ -n "${TABLES}" ] && [ "${TABLES}" != "None" ]; then
  echo "LEFTOVER [DynamoDB]: ${TABLES}"
  LEFTOVERS=$((LEFTOVERS + 1))
else
  echo "OK [DynamoDB]: 0 liveops-* tables for ${SESSION_ID}"
fi

# 7. Session VPCs, unattached EBS volumes, and Public Elastic IPs
VPCS=$(aws ec2 describe-vpcs \
  --region "${AWS_REGION}" \
  --filters "Name=tag:SessionId,Values=${SESSION_ID}" \
  --query 'Vpcs[].VpcId' \
  --output text || true)

if [ -n "${VPCS}" ] && [ "${VPCS}" != "None" ]; then
  echo "LEFTOVER [VPC]: ${VPCS}"
  LEFTOVERS=$((LEFTOVERS + 1))
else
  echo "OK [VPC]: 0 VPCs for ${SESSION_ID}"
fi

EIPS=$(aws ec2 describe-addresses \
  --region "${AWS_REGION}" \
  --filters "Name=tag:SessionId,Values=${SESSION_ID}" \
  --query 'Addresses[].AllocationId' \
  --output text || true)

if [ -n "${EIPS}" ] && [ "${EIPS}" != "None" ]; then
  echo "LEFTOVER [Elastic IP]: ${EIPS}"
  LEFTOVERS=$((LEFTOVERS + 1))
else
  echo "OK [Elastic IP]: 0 Elastic IPs for ${SESSION_ID}"
fi

VOLUMES=$(aws ec2 describe-volumes \
  --region "${AWS_REGION}" \
  --filters "Name=tag:SessionId,Values=${SESSION_ID}" \
  --query 'Volumes[].VolumeId' \
  --output text || true)

if [ -n "${VOLUMES}" ] && [ "${VOLUMES}" != "None" ]; then
  echo "LEFTOVER [EBS Volumes]: ${VOLUMES}"
  LEFTOVERS=$((LEFTOVERS + 1))
else
  echo "OK [EBS Volumes]: 0 volumes for ${SESSION_ID}"
fi

# 8. CloudWatch Log Groups
LOG_GROUPS=$(aws logs describe-log-groups \
  --region "${AWS_REGION}" \
  --query "logGroups[?contains(logGroupName, '${SESSION_ID}') && contains(logGroupName, 'liveops-')].logGroupName" \
  --output text || true)

if [ -n "${LOG_GROUPS}" ] && [ "${LOG_GROUPS}" != "None" ]; then
  echo "LEFTOVER [CloudWatch Logs]: ${LOG_GROUPS}"
  LEFTOVERS=$((LEFTOVERS + 1))
else
  echo "OK [CloudWatch Logs]: 0 log groups for ${SESSION_ID}"
fi

# 9. Cognito User Pools
POOLS=$(aws cognito-idp list-user-pools \
  --region "${AWS_REGION}" \
  --max-results 60 \
  --query "UserPools[?contains(Name, '${SESSION_ID}') && starts_with(Name, 'liveops-')].Id" \
  --output text || true)

if [ -n "${POOLS}" ] && [ "${POOLS}" != "None" ]; then
  echo "LEFTOVER [Cognito]: ${POOLS}"
  LEFTOVERS=$((LEFTOVERS + 1))
else
  echo "OK [Cognito]: 0 user pools for ${SESSION_ID}"
fi

echo "============================================================"
if [ "${LEFTOVERS}" -gt 0 ]; then
  echo "RESULT: FAILED — ${LEFTOVERS} resource category/categories still present for SessionId=${SESSION_ID}."
  echo "NEXT ACTION: Keep private Terraform state intact, inspect listed ARNs/IDs above, and re-run teardown."
  exit 1
fi

echo "RESULT: VERIFIED CLEAN — 0 session resources remain for SessionId=${SESSION_ID}."
exit 0

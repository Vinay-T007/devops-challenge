#!/bin/bash
#
# memory_check_all_ns.sh
# Reports pod memory usage across ALL namespaces. Read-only — no deletions.
# Tested against k8s v1.33.1 (kind) which defaults to cgroup v2.

THRESHOLD_MB=3000                       # flag pods above this, in MB
EXCLUDE_POD_REGEX="activemq|postgres|redis"
EXCLUDE_NS_REGEX="kube-system|kube-public|kube-node-lease|local-path-storage"

echo "----- Memory Check Started at $(date) -----"
printf "%-25s %-40s %12s\n" "NAMESPACE" "POD" "MEM(MB)"

namespaces=$(kubectl get ns --no-headers -o custom-columns=":metadata.name")

for ns in $namespaces; do

  if [[ $ns =~ $EXCLUDE_NS_REGEX ]]; then
    continue
  fi

  pods=$(kubectl get pods -n "$ns" --no-headers -o custom-columns=":metadata.name" 2>/dev/null)
  [[ -z "$pods" ]] && continue

  for pod in $pods; do

    if [[ $pod =~ $EXCLUDE_POD_REGEX ]]; then
      continue
    fi

    # Try cgroup v2 first, then fall back to cgroup v1.
    mem_usage=$(kubectl exec "$pod" -n "$ns" -- sh -c \
      'if [ -f /sys/fs/cgroup/memory.current ]; then \
         awk "{print \$1/1024/1024}" /sys/fs/cgroup/memory.current; \
       elif [ -f /sys/fs/cgroup/memory/memory.usage_in_bytes ]; then \
         awk "{print \$1/1024/1024}" /sys/fs/cgroup/memory/memory.usage_in_bytes; \
       fi' 2>/dev/null | tr -d '\r')

    if [[ -z "$mem_usage" ]]; then
      printf "%-25s %-40s %12s\n" "$ns" "$pod" "n/a"
      continue
    fi

    mem_int=${mem_usage%.*}
    flag=""
    if (( mem_int > THRESHOLD_MB )); then
      flag="  <-- above ${THRESHOLD_MB}MB"
    fi

    printf "%-25s %-40s %9.1f%s\n" "$ns" "$pod" "$mem_usage" "$flag"

  done
done

echo "----- Memory Check Finished at $(date) -----"

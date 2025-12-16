#!/usr/bin/env bash
# VM health check for Ubuntu
# Usage: ./vm_health.sh [explain]
# Exit codes: 0 = healthy, 1 = not healthy, 2 = usage/error
#
# Rule implemented:
# - threshold = 60%
# - if ANY (cpu OR memory OR disk) is >= 60% -> "NOT HEALTHY" (safer interpretation)
# - otherwise -> "HEALTHY"
#
# The script prints a short summary by default. If the command-line argument
# "explain" is provided, it prints the measured values and which metric(s)
# caused the VM to be considered not healthy.
set -u

THRESHOLD=60

# Read CPU usage by sampling /proc/stat twice (1s apart) and computing percentage used.
get_cpu_usage() {
  # returns CPU usage as a floating point number (e.g. 12.3)
  read -r total1 idle1 < <(awk '/^cpu /{idle=$5; for(i=2;i<=NF;i++) total+=$i; print total, idle}' /proc/stat)
  sleep 1
  read -r total2 idle2 < <(awk '/^cpu /{idle=$5; for(i=2;i<=NF;i++) total+=$i; print total, idle}' /proc/stat)

  dt=$((total2 - total1))
  di=$((idle2 - idle1))

  # Protect against division by zero
  if [ "$dt" -le 0 ]; then
    echo "0.0"
    return
  fi

  # compute used% = (dt - di) / dt * 100
  awk -v dt="$dt" -v di="$di" 'BEGIN { printf("%.1f", (dt - di) / dt * 100) }'
}

# Get memory usage using /proc/meminfo: use MemTotal and MemAvailable
get_mem_usage() {
  # returns memory usage percent as floating point number
  local total available used
  total=$(awk '/MemTotal:/ {print $2}' /proc/meminfo)     # kB
  available=$(awk '/MemAvailable:/ {print $2}' /proc/meminfo) # kB (available includes cache reclaimable)
  if [ -z "$total" ] || [ -z "$available" ] || [ "$total" -le 0 ]; then
    echo "0.0"
    return
  fi
  used=$((total - available))
  awk -v used="$used" -v total="$total" 'BEGIN { printf("%.1f", used / total * 100) }'
}

# Get disk usage for root filesystem
get_disk_usage() {
  # returns integer percent (e.g. 42)
  # use df and strip the percent sign
  df --output=pcent / 2>/dev/null | tail -1 | tr -dc '0-9' || echo "0"
}

# Print a short usage message
usage() {
  cat <<EOF
Usage: $0 [explain]
  explain   print detailed reasons (values & which metrics exceeded threshold)
EOF
}

main() {
  # allow optional 'explain' argument
  explain=false
  if [ "$#" -gt 1 ]; then
    usage
    exit 2
  fi
  if [ "$#" -eq 1 ]; then
    case "$1" in
      explain) explain=true ;;
      -h|--help) usage; exit 0 ;;
      *) echo "Unknown argument: $1"; usage; exit 2 ;;
    esac
  fi

  cpu=$(get_cpu_usage)
  mem=$(get_mem_usage)
  disk=$(get_disk_usage)

  # Determine health. Use >= THRESHOLD to treat 60% and above as not healthy.
  cpu_unhealthy=$(awk -v v="$cpu" -v t="$THRESHOLD" 'BEGIN{print (v+0 >= t) ? 1 : 0}')
  mem_unhealthy=$(awk -v v="$mem" -v t="$THRESHOLD" 'BEGIN{print (v+0 >= t) ? 1 : 0}')
  disk_unhealthy=$(awk -v v="$disk" -v t="$THRESHOLD" 'BEGIN{print (v+0 >= t) ? 1 : 0}')

  any_unhealthy=$(( cpu_unhealthy || mem_unhealthy || disk_unhealthy ))

  if [ "$any_unhealthy" -eq 1 ]; then
    echo "VM HEALTH: NOT HEALTHY"
    if [ "$explain" = true ]; then
      echo "Details (threshold = ${THRESHOLD}%):"
      printf "  CPU usage:    %5s%%\n" "$cpu"
      printf "  Memory usage: %5s%%\n" "$mem"
      printf "  Disk usage:   %5s%%\n" "$disk"
      echo "Reasons:"
      [ "$cpu_unhealthy" -eq 1 ] && printf "  - CPU usage (%.1f%%) is >= %d%%\n" "$cpu" "$THRESHOLD"
      [ "$mem_unhealthy" -eq 1 ] && printf "  - Memory usage (%.1f%%) is >= %d%%\n" "$mem" "$THRESHOLD"
      [ "$disk_unhealthy" -eq 1 ] && printf "  - Disk usage (%s%%) is >= %d%%\n" "$disk" "$THRESHOLD"
    fi
    exit 1
  else
    echo "VM HEALTH: HEALTHY"
    if [ "$explain" = true ]; then
      echo "Details (threshold = ${THRESHOLD}%):"
      printf "  CPU usage:    %5s%%\n" "$cpu"
      printf "  Memory usage: %5s%%\n" "$mem"
      printf "  Disk usage:   %5s%%\n" "$disk"
      echo "All measured values are below the threshold."
    fi
    exit 0
  fi
}

main "$@"
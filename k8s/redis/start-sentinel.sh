#!/bin/sh
# Khởi động một Sentinel. 3 Sentinel theo dõi bản chính; ít nhất 2 cái cùng thấy nó chết thì bầu bản sao lên thay.
#   SELF, FIRST_MASTER: như start-redis.sh
set -u
NAME="${MASTER_NAME:-ve}"
CONF="${SENTINEL_DIR:-/data}/sentinel.conf"

ip_of() {
  until ip=$(getent hosts "$1" | awk '{print $1; exit}') && [ -n "$ip" ]; do sleep 0.5; done
  echo "$ip"
}

# Sentinel tự ghi trạng thái (ai đang là bản chính) vào file này, nên chỉ tạo ở lần chạy đầu tiên.
if [ ! -s "$CONF" ]; then
  cat >"$CONF" <<CFG
port 26379
dir /tmp
sentinel announce-ip $(ip_of "$SELF")
sentinel monitor $NAME $(ip_of "$FIRST_MASTER") 6379 2
sentinel down-after-milliseconds $NAME 3000
sentinel failover-timeout $NAME 10000
sentinel parallel-syncs $NAME 2
CFG
fi

exec redis-sentinel "$CONF"

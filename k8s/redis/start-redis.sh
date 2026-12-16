#!/bin/sh
# Khởi động một nút Redis trong cụm 1 bản chính + 2 bản sao do Sentinel quản lý.
# Dùng chung cho docker compose và Kubernetes.
#   SELF          tên của nút này (vd redis-0). Tên phải trỏ tới một IP CỐ ĐỊNH, không đổi khi nút chết rồi bật lại:
#                 docker compose đặt ipv4_address, Kubernetes tạo một Service riêng cho từng nút.
#   FIRST_MASTER  nút làm bản chính ở lần chạy đầu tiên
#   SENTINELS     danh sách sentinel, cách nhau bằng dấu cách (vd "sentinel-0 sentinel-1 sentinel-2")
set -u
NAME="${MASTER_NAME:-ve}"
log() { echo "[start-redis] $*"; }

# Các nút nhận diện nhau bằng IP chứ không bằng tên: nút chết thì tên của nó biến mất khỏi DNS,
# Sentinel bị đứng trong lúc dò tên, tự vào chế độ TILT và không bầu bản chính mới trong 30 giây.
ip_of() {
  until ip=$(getent hosts "$1" | awk '{print $1; exit}') && [ -n "$ip" ]; do sleep 0.5; done
  echo "$ip"
}
SELF_IP=$(ip_of "$SELF")

ask() { # ask <lệnh sentinel...>: hỏi lần lượt, lấy câu trả lời đầu tiên
  for s in $SENTINELS; do
    r=$(timeout 1 redis-cli -h "$s" -p 26379 "$@" 2>/dev/null) && [ -n "$r" ] && echo "$r" && return 0
  done
  return 1
}
master() { ask SENTINEL GET-MASTER-ADDR-BY-NAME "$NAME" | head -1; }
# Có bản sao nào đang sống để thay chỗ không?
healthy_replica() {
  ask SENTINEL REPLICAS "$NAME" | grep -A1 '^flags$' | grep -vE '^(flags|--)$' | grep -qvE 'down|disconnected'
}

i=0
M=$(master)
while [ -z "$M" ] && [ $i -lt 30 ]; do
  i=$((i + 1)); sleep 1; M=$(master)
done
[ -z "$M" ] && M=$(ip_of "$FIRST_MASTER") && log "không hỏi được sentinel nào, dùng $M làm bản chính"

# Nút này từng là bản chính và vừa bật lại, trong khi bản sao vẫn đang sống. KHÔNG được làm bản chính ngay:
# dữ liệu trên đĩa có thể thiếu vài lượt mua cuối, mà các bản sao sẽ chép theo => mất vé đã bán.
# Chờ Sentinel bầu bản khác (bản có dữ liệu mới nhất), rồi vào làm bản sao của nó.
if [ "$M" = "$SELF_IP" ] && healthy_replica; then
  log "từng là bản chính, chờ Sentinel bầu bản khác"
  i=0
  while [ "$M" = "$SELF_IP" ] && [ $i -lt 40 ]; do
    i=$((i + 1)); sleep 0.5; M=$(master); M="${M:-$SELF_IP}"
  done
fi

set -- --dir /data --port 6379 \
  --appendonly yes --appendfsync everysec --save "" \
  --maxmemory-policy noeviction \
  --replica-announce-ip "$SELF_IP" --replica-announce-port 6379 \
  --repl-diskless-sync-delay 1 --repl-backlog-size 32mb \
  --min-replicas-to-write 1 --min-replicas-max-lag 5
# min-replicas-to-write: bản chính bị cô lập khỏi mọi bản sao thì ngừng nhận ghi (chọn nhất quán, hy sinh sẵn sàng).

if [ "$M" = "$SELF_IP" ]; then
  log "$SELF chạy làm BẢN CHÍNH"
else
  log "$SELF chạy làm bản sao của $M"
  set -- "$@" --replicaof "$M" 6379
fi
exec redis-server "$@"

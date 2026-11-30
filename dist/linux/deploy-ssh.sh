#!/bin/sh
set -eu
if [ "$#" -lt 1 ]; then
  echo "用法: ./deploy-ssh.sh user@上位机 [/dev/ttyUSB0]"
  exit 1
fi
TARGET=$1
PORT=${2:-/dev/ttyUSB0}
DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
ARCH=$(ssh -o StrictHostKeyChecking=accept-new "$TARGET" uname -m)
case "$ARCH" in
  x86_64) BIN=usart-status-amd64 ;;
  aarch64|arm64) BIN=usart-status-arm64 ;;
  *) echo "不支持的架构: $ARCH"; exit 1 ;;
esac
ssh "$TARGET" "mkdir -p /tmp/usart-status-deploy"
scp "$DIR/$BIN" "$TARGET:/tmp/usart-status-deploy/usart-status"
scp "$DIR/usart-status.service" "$DIR/config.json" "$TARGET:/tmp/usart-status-deploy/"
ESCAPED=$(printf '%s' "$PORT" | sed "s/'/'\\\\''/g")
ssh "$TARGET" "PORT='$ESCAPED' sh -s" <<'EOF'
set -eu
sudo install -m 755 /tmp/usart-status-deploy/usart-status /usr/local/bin/usart-status
sudo mkdir -p /etc/usart-status
sudo cp /tmp/usart-status-deploy/config.json /etc/usart-status/config.json
sudo sed -i "s#\"port\": *\"[^\"]*\"#\"port\": \"${PORT}\"#" /etc/usart-status/config.json
sudo cp /tmp/usart-status-deploy/usart-status.service /etc/systemd/system/usart-status.service
sudo systemctl daemon-reload
sudo systemctl enable --now usart-status.service
sudo systemctl restart usart-status.service
EOF
echo "已部署到 $TARGET ，串口 $PORT"

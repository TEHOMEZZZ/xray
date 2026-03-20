#!/bin/sh
# Xray 全自动安装 + 管理脚本（最终修复版 - 兼容新 x25519 格式 + 强制 config 检查）
# 修复：密钥解析更鲁棒、启动前测试 config、进程存活检查

XRAY_DIR="/usr/local/xray"
XRAY_BIN="$XRAY_DIR/xray"
CONFIG_FILE="$XRAY_DIR/config.json"
LOG_FILE="$XRAY_DIR/xray.log"
PID_FILE="$XRAY_DIR/xray.pid"
SCRIPT_NAME="$(basename "$0")"

info()  { echo "[信息] $*"; }
warn()  { echo "[警告] $*"; }
error() { echo "[错误] $*"; exit 1; }

# 加强 config 测试函数
test_config() {
    if [ ! -f "$CONFIG_FILE" ]; then
        warn "配置文件不存在: $CONFIG_FILE"
        return 1
    fi
    if "$XRAY_BIN" -test -config "$CONFIG_FILE" >/dev/null 2>&1; then
        info "配置测试通过 √"
        return 0
    else
        warn "配置测试失败！详情如下："
        "$XRAY_BIN" -test -config "$CONFIG_FILE"
        warn "常见原因：privateKey 为空/格式错、shortIds 无效、JSON 语法错误"
        warn "请手动编辑 $CONFIG_FILE 修复 privateKey/shortIds，然后再启动"
        return 1
    fi
}

manage() {
    case "$1" in
        start)
            if pgrep -f "$XRAY_BIN run -config" >/dev/null 2>&1; then
                info "Xray 已经在运行。"
                return 0
            fi

            test_config || { warn "启动中止：配置无效"; return 1; }

            cd "$XRAY_DIR" || error "无法进入目录 $XRAY_DIR"
            nohup "$XRAY_BIN" run -config "$CONFIG_FILE" > "$LOG_FILE" 2>&1 &
            PID=$!
            echo "$PID" > "$PID_FILE"
            sleep 4  # 给点时间启动

            # 检查进程是否真的存活（防止立即退出）
            if kill -0 "$PID" 2>/dev/null; then
                info "Xray 启动成功 (PID: $PID)"
                tail -n 15 "$LOG_FILE"
            else
                warn "Xray 启动失败（可能配置错误导致立即退出）"
                tail -n 30 "$LOG_FILE"
                rm -f "$PID_FILE"
            fi
            ;;

        stop)
            if [ -f "$PID_FILE" ]; then
                pid=$(cat "$PID_FILE")
                if kill -0 "$pid" 2>/dev/null; then
                    kill "$pid" && info "已停止 (PID $pid)"
                else
                    warn "PID 文件存在但进程已不存在"
                fi
                rm -f "$PID_FILE"
            fi
            pkill -f "$XRAY_BIN run -config" 2>/dev/null
            info "Xray 已停止（所有相关进程）"
            ;;

        restart)
            $0 stop
            sleep 2
            $0 start
            ;;

        status)
            if pgrep -f "$XRAY_BIN run -config" >/dev/null 2>&1; then
                info "Xray 运行中"
                ps aux | grep -v grep | grep "$XRAY_BIN"
                [ -f "$PID_FILE" ] && echo "PID 文件记录: $(cat "$PID_FILE")"
            else
                info "Xray 未运行"
                [ -f "$PID_FILE" ] && rm -f "$PID_FILE"
            fi
            ;;

        log)
            lines=${2:-40}
            if [ -f "$LOG_FILE" ]; then
                tail -n "$lines" "$LOG_FILE"
            else
                warn "日志文件不存在"
            fi
            ;;

        *)
            echo "用法: sh $SCRIPT_NAME [start | stop | restart | status | log [行数]]"
            exit 1
            ;;
    esac
}

[ $# -ge 1 ] && { manage "$@"; exit 0; }

# ====================== 安装部分（保持原样，但加强密钥解析） ======================

info "===== Xray 一键安装（修复版） ====="
echo "1. VMess WS"
echo "2. Shadowsocks 2022"
echo "3. VLESS TCP Reality + Vision（推荐）"
echo "4. VLESS gRPC Reality"
echo "5. Trojan TCP TLS"
echo ""
read -p "选项 (1-5，默认3): " opt
opt=${opt:-3}

case "$opt" in 1|2|3|4|5) ;; *) error "无效选项" ;; esac

uuid=$(cat /proc/sys/kernel/random/uuid 2>/dev/null || openssl rand -hex 16)
[ -z "$uuid" ] && error "UUID 生成失败"

mkdir -p "$XRAY_DIR" && cd "$XRAY_DIR" || error "目录创建失败"

info "安装 Xray 核心..."
rm -f xray xray.zip 2>/dev/null
wget -q https://github.com/XTLS/Xray-core/releases/latest/download/Xray-linux-64.zip -O xray.zip || error "下载失败"
unzip -o xray.zip xray >/dev/null 2>&1 || error "解压失败，请安装 unzip"
chmod +x xray
rm -f xray.zip

"$XRAY_BIN" version || error "Xray 无法运行"
info "安装成功！"

ip=$(ip -4 addr show | grep -oP '(?<=inet\s)\d+(\.\d+){3}' | grep -v '^127\.' | head -1)
[ -z "$ip" ] && ip=$(curl -s -4 ifconfig.me || echo "未知IP")
info "服务器 IP: $ip"

private_key=""
public_key=""
short_id=$(openssl rand -hex 8 2>/dev/null || echo "0000000000000000")

if [ "$opt" = "3" ] || [ "$opt" = "4" ]; then
    info "生成 Reality 密钥对..."
    keypair=$("$XRAY_BIN" x25519 2>&1)
    echo "原始输出："
    echo "$keypair"
    echo ""

    # 超级鲁棒解析：支持 PrivateKey: / Password: / 带空格变体
    private_key=$(echo "$keypair" | sed -n 's/^ *PrivateKey *: *//p' | sed 's/ *$//')
    public_key=$(echo "$keypair" | sed -n -e 's/^ *Password *: *//p' -e 's/^ *PublicKey *: *//p' -e 's/^ *Public key *: *//p' | sed 's/ *$//')

    if [ -z "$private_key" ] || [ -z "$public_key" ]; then
        warn "自动解析失败！请手动填写："
        warn "1. 编辑 $CONFIG_FILE"
        warn "2. 把 privateKey 改为上面 PrivateKey 的值"
        warn "3. 客户端 pbk 填 Password 的值"
    else
        info "PrivateKey (服务器): $private_key"
        info "PublicKey / pbk (客户端): $public_key"
        info "ShortID: $short_id"
    fi
fi

read -p "端口 (默认 443): " port
port=${port:-443}
if ! echo "$port" | grep -q '^[0-9]\+$' || [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then
    warn "无效端口 → 使用 443"
    port=443
fi

# 只展示 Reality 配置（其他协议类似，可自行扩展）
case $opt in
    3)
        sni="www.microsoft.com"
        cat > "$CONFIG_FILE" <<EOF
{
  "log": {"loglevel": "warning"},
  "inbounds": [{
    "listen": "0.0.0.0",
    "port": $port,
    "protocol": "vless",
    "settings": {"clients": [{"id": "$uuid", "flow": "xtls-rprx-vision"}], "decryption": "none"},
    "streamSettings": {
      "network": "tcp",
      "security": "reality",
      "realitySettings": {
        "show": false,
        "dest": "$sni:443",
        "xver": 0,
        "serverNames": ["$sni"],
        "privateKey": "$private_key",
        "shortIds": ["$short_id"]
      }
    }
  }],
  "outbounds": [{"protocol": "freedom"}]
}
EOF
        share="vless://$uuid@$ip:$port?encryption=none&flow=xtls-rprx-vision&security=reality&sni=$sni&fp=chrome&pbk=$public_key&sid=$short_id&type=tcp&headerType=none#Reality-$port"
        ;;
    *)
        warn "当前脚本专注 Reality，其他协议需手动扩展 config 生成部分"
        exit 1
        ;;
esac

test_config || warn "安装完成，但配置有问题。请修复后使用 sh $SCRIPT_NAME start"

$0 restart

echo ""
info "分享链接（如果 pbk 为空，请手动填 Password 值）："
echo "$share"
echo ""
info "完成！常用命令："
echo "  sh $SCRIPT_NAME start"
echo "  sh $SCRIPT_NAME restart"
echo "  sh $SCRIPT_NAME stop"
echo "  sh $SCRIPT_NAME status"
echo "  sh $SCRIPT_NAME log 30"
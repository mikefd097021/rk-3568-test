#!/bin/sh
# read_id.sh — 讀出 IDS 測試程式（hw_test_gui.py）所用的 product 與 serial(SID)
#
# 邏輯與 hwtest/arm/hw_test_gui.py 完全一致：
#   product : /sys/class/dmi/id/product_name（只有 x86 有）
#             ARM 則讀 device tree 的 model，並去掉尾端的 " Board"
#   serial  : /sys/class/dmi/id/product_serial 或 board_serial（過濾佔位值）；
#             ARM 則讀 /proc/device-tree/serial-number
#   cpu     : device tree 的 compatible 的「最後一項」
#   id      : 沒有 UUID 且有 serial → serial 轉小寫、非 [A-Za-z0-9_.-] 換成 _
#             否則 uuid_mac，兩個都沒有就用 hostname
#
# 用法：
#   sh read_id.sh            # 人看的格式
#   sh read_id.sh --json     # 跟報告 JSON 的 device 欄位一樣的格式
#
# 對應的 Python 原始碼（hwtest/arm/hw_test_gui.py）：
#   112-117  read_first()
#   568-574  device_tree()
#   577-613  device_info()   （product / serial / uuid / cpu）
#   2858-2870 ethernet_macs()
#   2873-2880 device_id()
#
# 單行參考命令
#   P=$(tr '\000' ' ' < /proc/device-tree/model | sed 's/^[[:space:]]*//;s/[[:space:]]*$//;s/ Board//g'); S=$(tr '\000' ' ' < /proc/device-tree/serial-number | sed 's/^[[:space:]]*//;s/[[:space:]]*$//'); echo "product=$P"; echo "serial=$S"; echo "id=$(printf '%s' "$S" | tr 'A-Z' 'a-z' | sed 's/[^A-Za-z0-9_.-]/_/g')"

DT=/proc/device-tree
DMI=/sys/class/dmi/id

# --- device tree 屬性 ---------------------------------------------------
# Python: open(p,'rb').read().replace(b'\x00', b' ').decode('ascii','replace').strip()
# shell : NUL 換成空白，再去掉頭尾空白
dt_read() {
    [ -r "$DT/$1" ] || return 0
    tr '\000' ' ' < "$DT/$1" 2>/dev/null |
        sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

# --- 一般檔案 -----------------------------------------------------------
# Python: read_first(path) → 讀不到、讀到空字串都當成沒有
read_first() {
    for f in "$@"; do
        [ -r "$f" ] || continue
        v=$(cat "$f" 2>/dev/null | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
        [ -n "$v" ] && { printf '%s' "$v"; return 0; }
    done
    return 0
}

# --- product (hw_test_gui.py:580, 607) ----------------------------------
product=$(read_first "$DMI/product_name")
[ -n "$product" ] || product=$(dt_read model | sed 's/ Board//g')

# --- serial (hw_test_gui.py:581-583, 608) -------------------------------
# 佔位序號過濾：字串裡含 "o.e.m" 或 "default" 的不算真正的序號
serial=""
for f in "$DMI/product_serial" "$DMI/board_serial"; do
    v=$(read_first "$f")
    [ -n "$v" ] || continue
    low=$(printf '%s' "$v" | tr 'A-Z' 'a-z')
    case "$low" in
        *o.e.m*|*default*) continue ;;
    esac
    serial="$v"
    break
done
[ -n "$serial" ] || serial=$(dt_read serial-number)

# --- cpu (hw_test_gui.py:609-612) ---------------------------------------
# compatible 是字串陣列，程式只取「最後一項」
compat=$(dt_read compatible)
soc=$(printf '%s' "$compat" | tr ' \t' '\n\n' | grep -v '^$' | tail -n 1)
cpu=""
if [ -n "$soc" ]; then
    vendor=${soc%%,*}
    chip=${soc#*,}
    [ "$chip" = "$soc" ] && chip=""
    vendor=$(printf '%s' "$vendor" | awk '{print toupper(substr($0,1,1)) tolower(substr($0,2))}')
    chip=$(printf '%s' "$chip" | tr 'a-z' 'A-Z')
    cpu=$(printf '%s %s' "$vendor" "$chip" |
          sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
fi

# --- uuid (x86 才有) ----------------------------------------------------
uuid=$(read_first "$DMI/product_uuid" | tr 'A-Z' 'a-z')

# --- 實體網路卡的 MAC (hw_test_gui.py:2858-2870) -------------------------
# 報告的 mac 欄位是「介名 + 空白 + MAC」用 ", " 串起來（hw_test_gui.py:3339）
# device_id() 只用到「第一個」MAC
macs_all=""
mac=""
for n in $(ls /sys/class/net 2>/dev/null | sort); do
    case "$n" in eth*|en*) ;; *) continue ;; esac
    case "$n" in *:*) continue ;; esac
    m=$(read_first "/sys/class/net/$n/address")
    [ -n "$m" ] || continue
    [ "$m" = "00:00:00:00:00:00" ] && continue
    macs_all="${macs_all:+$macs_all, }$n $m"
    [ -z "$mac" ] && mac=$(printf '%s' "$m" | tr -d ':')
done

# --- device id (hw_test_gui.py:2873-2880) -------------------------------
if [ -z "$uuid" ] && [ -n "$serial" ]; then
    id=$(printf '%s' "$serial" | tr 'A-Z' 'a-z' | sed 's/[^A-Za-z0-9_.-]/_/g')
else
    id="$uuid"
    [ -n "$mac" ] && id="${id:+$id_}$mac"
    [ -z "$id" ] && id=$(hostname)
fi

# --- 輸出 ---------------------------------------------------------------
if [ "$1" = "--json" ]; then
    printf '{\n'
    printf '  "hostname": "%s",\n' "$(hostname)"
    printf '  "product": "%s",\n' "$product"
    printf '  "serial": "%s",\n' "$serial"
    printf '  "cpu": "%s",\n' "$cpu"
    printf '  "uuid": "%s",\n' "$uuid"
    printf '  "mac": "%s",\n' "$macs_all"
    printf '  "id": "%s"\n' "$id"
    printf '}\n'
    exit 0
fi

echo "=================================================="
echo " IDS 測試程式讀到的裝置身分"
echo "=================================================="
printf ' product (機型) : %s\n' "$product"
printf ' serial  (序號) : %s\n' "$serial"
printf ' cpu            : %s\n' "$cpu"
printf ' uuid           : %s\n' "$uuid"
printf ' mac            : %s\n' "$macs_all"
printf ' device id      : %s\n' "$id"
echo "--------------------------------------------------"
echo " 來源檔案（原始值，未加工）："
printf '   %s/model          = [%s]\n' "$DT" "$(dt_read model)"
printf '   %s/compatible     = [%s]\n' "$DT" "$(dt_read compatible)"
printf '   %s/serial-number  = [%s]\n' "$DT" "$(dt_read serial-number)"
echo "=================================================="

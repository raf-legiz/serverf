#!/usr/bin/env bash
# RAF DOCS: находит директивы в sshd_config, заменяет значения и выводит отчёт.
# Скрипт сам спросит значения: вставьте конфиг из генератора или введите по шагам.
# Запуск: sudo bash ssh-apply.sh [--dry-run] [--yes] [--force] [--file ПУТЬ]
#   --dry-run  показать изменения, ничего не записывая
#   --yes      не спрашивать подтверждение
#   --force    не проверять наличие ключей у пользователей
#   --plain    обычный текстовый режим без графической оболочки
#   Пустое значение или «-» при вводе: директиву не трогать.

PORT=""; AUTH=""; ROOT=""; PASS=""; LOG=""; X11=""; USERS=""; GOT=0

FILE=/etc/ssh/sshd_config
SSHD="${SSHD:-$(command -v sshd || echo /usr/sbin/sshd)}"
DRY=0; YES=0; FORCE=0; PLAIN=0
while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) DRY=1 ;;
        --yes|-y) YES=1 ;;
        --force) FORCE=1 ;;
        --plain) PLAIN=1 ;;
        --file) shift; FILE="${1:-}" ;;
        *) echo "Неизвестный параметр: $1"; exit 2 ;;
    esac
    shift
done

if [ -t 1 ]; then G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; B=$'\e[1m'; N=$'\e[0m'
else G=""; Y=""; R=""; B=""; N=""; fi

DONE=(); SAME=(); WARN=(); FAIL=(); BAK=""
log_add() { LOG_L+=("$1|$2"); [ "$TUI_ACTIVE" -eq 1 ] && draw_bottom; }
r_done() { DONE+=("$1"); log_add G "[СДЕЛАНО] $1"; }
r_same() { SAME+=("$1"); log_add N "[БЕЗ ИЗМЕНЕНИЙ] $1"; }
r_warn() { WARN+=("$1"); log_add Y "[ВНИМАНИЕ] $1"; }
r_fail() { FAIL+=("$1"); log_add R "[НЕ СДЕЛАНО] $1"; }

finish() {
    local m
    if [ "$TUI_ACTIVE" -eq 1 ]; then
        log_add B "Итого: сделано ${#DONE[@]}, без изменений ${#SAME[@]}, предупреждений ${#WARN[@]}, не сделано ${#FAIL[@]}"
        footer "Готово. Нажмите Enter, чтобы выйти: полный отчёт останется в терминале"
        read -r _ </dev/tty; tui_off
    fi
    echo; echo "${B}=============== ОТЧЁТ ===============${N}"
    for m in "${DONE[@]}"; do echo "${G}[СДЕЛАНО]${N}       $m"; done
    for m in "${SAME[@]}"; do echo "[БЕЗ ИЗМЕНЕНИЙ] $m"; done
    for m in "${WARN[@]}"; do echo "${Y}[ВНИМАНИЕ]${N}      $m"; done
    for m in "${FAIL[@]}"; do echo "${R}[НЕ СДЕЛАНО]${N}    $m"; done
    echo "--------------------------------------"
    echo "Сделано: ${#DONE[@]} | без изменений: ${#SAME[@]} | предупреждений: ${#WARN[@]} | не сделано: ${#FAIL[@]}"
    [ -n "$BAK" ] && echo "Ручной откат: cp -a $BAK $FILE && systemctl reload ssh"
    [ "${#FAIL[@]}" -eq 0 ] && exit 0 || exit 1
}

reload_ssh() { systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null; }

rollback() {
    if cp -a "$BAK" "$FILE" && reload_ssh; then r_warn "Выполнен автоматический откат к $BAK"
    else r_fail "Автоматический откат не удался, восстановите $BAK вручную"; fi
}

# ---------- Графическая оболочка (терминальный интерфейс) ----------
# Слева: логотип и описание. Справа сверху: ввод кода. Справа снизу: отчёт.
WI="  "; TUI_ACTIVE=0; LOG_L=(); PANEL=(); ANS_L=(); PASTED=(); TOP_TITLE=""
case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in *[Uu][Tt][Ff]-8*|*[Uu][Tt][Ff]8*) ;; *) export LC_ALL=C.UTF-8 ;; esac

at() { printf '\e[%d;%dH' "$1" "$2"; }
set_color() { case "$1" in G) printf '\e[32m' ;; Y) printf '\e[33m' ;; R) printf '\e[31m' ;; B) printf '\e[1m' ;; C) printf '\e[36m' ;; D) printf '\e[2m' ;; *) printf '\e[0m' ;; esac; }

# Перенос текста по словам: результат в массиве WR.
wrap_to() {
    local w="$1" line="" word; local -a words
    WR=(); read -ra words <<<"$2"
    for word in "${words[@]}"; do
        while [ "${#word}" -gt "$w" ]; do
            [ -n "$line" ] && { WR+=("$line"); line=""; }
            WR+=("${word:0:w}"); word="${word:w}"
        done
        if [ -z "$line" ]; then line="$word"
        elif [ $((${#line} + 1 + ${#word})) -le "$w" ]; then line="$line $word"
        else WR+=("$line"); line="$WI$word"; fi
    done
    [ -n "$line" ] && WR+=("$line")
    [ "${#WR[@]}" -eq 0 ] && WR=("")
}

# draw_panel СТРОКА СТОЛБЕЦ ШИРИНА ВЫСОТА "Заголовок" head|tail (содержимое: массив PANEL, строки вида "Цвет|текст")
draw_panel() {
    local r=$1 c=$2 w=$3 h=$4 title=$5 mode=$6 inner=$(($3 - 4)) ih=$(($4 - 2))
    local i d s e txt col pad start; local -a VL=()
    [ "${#title}" -gt $((w - 6)) ] && title="${title:0:$((w - 6))}"
    d=$((w - 5 - ${#title})); s=$(printf '%*s' "$d" "")
    printf '\e[36m'; at "$r" "$c"; printf '┌─ %s %s┐' "$title" "${s// /─}"
    s=$(printf '%*s' $((w - 2)) ""); at $((r + h - 1)) "$c"; printf '└%s┘\e[0m' "${s// /─}"
    for e in "${PANEL[@]}"; do
        col=${e%%|*}; txt=${e#*|}
        if [ "$col" = L ]; then VL+=("C|$txt"); continue; fi
        wrap_to "$inner" "$txt"
        for s in "${WR[@]}"; do VL+=("$col|$s"); done
    done
    start=0; [ "$mode" = tail ] && [ "${#VL[@]}" -gt "$ih" ] && start=$((${#VL[@]} - ih))
    for ((i = 0; i < ih; i++)); do
        e="${VL[$((start + i))]-}"; col=N; txt=""
        [ -n "$e" ] && { col=${e%%|*}; txt=${e#*|}; }
        pad=$((inner - ${#txt})); [ "$pad" -lt 0 ] && pad=0
        at $((r + 1 + i)) "$c"; printf '\e[36m│\e[0m'
        set_color "$col"; printf ' %s%*s \e[0m' "$txt" "$pad" ""; printf '\e[36m│\e[0m'
    done
}

draw_left() {
    PANEL=("L|    ▄█████████▄" "L|    ██  RAF  ██" "L|    ██  DOCS ██" "L|     ▀███████▀" "L|       ▀███▀" "N|" "B|SSH APPLY" "D|Применение настроек SSH" "N|"
        "N|Принимает код из генератора, показывает, что изменится, и после подтверждения сам настраивает sshd." "N|"
        "N|Перед записью делает резервную копию, проверяет конфиг (sshd -t), перезагружает службу и при сбое откатывается." "N|"
        "D|Enter на пустой строке: закончить ввод." "D|Ctrl+C: выйти без изменений.")
    WI=""; draw_panel 1 1 "$LW" $((TR - 1)) "RAF DOCS" head; WI="  "
}
draw_top() { draw_panel 1 $((LW + 1)) "$RW" "$TH" "$TOP_TITLE" tail; }
draw_bottom() {
    local save=("${PANEL[@]}"); PANEL=("${LOG_L[@]}")
    draw_panel $((TH + 1)) $((LW + 1)) "$RW" "$BH" "Отчёт: что сделано" tail
    PANEL=("${save[@]}")
}
footer() { printf '\e[?25l'; at "$TR" 1; printf '\e[2K\e[7m %s \e[0m' "$1"; }
footer_prompt() {
    local v; printf '\e[?25h'; at "$TR" 1; printf '\e[2K\e[7m %s \e[0m ' "$1"
    IFS= read -r v </dev/tty || return 1
    printf '\e[?25l'; printf -v "$2" '%s' "$v"
}
tui_off() {
    if [ "$TUI_ACTIVE" -eq 1 ]; then stty echo </dev/tty 2>/dev/null; printf '\e[?25h\e[?1049l'; TUI_ACTIVE=0; fi
}
tui_start() {
    [ "$PLAIN" -eq 0 ] && [ -t 1 ] && command -v tput >/dev/null 2>&1 || return 0
    TC=$(tput cols 2>/dev/null); TR=$(tput lines 2>/dev/null)
    [ "${TC:-0}" -ge 80 ] && [ "${TR:-0}" -ge 24 ] || return 0
    LW=$((TC / 3)); [ "$LW" -gt 36 ] && LW=36; [ "$LW" -lt 28 ] && LW=28
    RW=$((TC - LW)); TH=$(((TR - 1) * 45 / 100)); BH=$((TR - 1 - TH))
    TUI_ACTIVE=1; printf '\e[?1049h\e[2J\e[?25l'
    draw_left; TOP_TITLE="Код"; PANEL=(); draw_top; draw_bottom
}
tui_paste() {
    local line
    TOP_TITLE="Вставьте код из генератора"
    PANEL=("D|Вставьте сюда все строки сразу: Port 45325, PermitRootLogin no и т. д." "D|Закончите пустой строкой. Сразу Enter: ввод по шагам."); draw_top
    footer "Вставьте код, затем нажмите Enter на пустой строке"
    stty -echo </dev/tty 2>/dev/null
    while IFS= read -r line </dev/tty; do
        [ -z "$line" ] && break
        parse_line "$line"; PASTED+=("N|${line%$'\r'}"); PANEL=("${PASTED[@]}"); draw_top
    done
    stty echo </dev/tty 2>/dev/null
}
cleanup() { tui_off; [ -n "${WORK:-}" ] && rm -f "$WORK" "$WORK.new"; }
trap cleanup EXIT; trap 'exit 130' INT TERM

# ---------- Предварительные проверки ----------
[ "$(id -u)" -eq 0 ] || { r_fail "Нужны права root: запустите через sudo"; finish; }
[ -f "$FILE" ] || { r_fail "Файл не найден: $FILE"; finish; }
[ -x "$SSHD" ] || { r_fail "sshd не найден ($SSHD)"; finish; }
if [ "$USERS" = "USER" ]; then
    r_fail "AllowUsers: осталась заглушка USER. Введите настоящее имя пользователя"; finish
fi

# ---------- Ввод данных ----------
valid() {
    case "$1" in
        PORT) [[ "$2" =~ ^[0-9]+$ ]] && [ "$2" -ge 1 ] && [ "$2" -le 65535 ] ;;
        AUTH) case "$2" in publickey|"publickey,password"|"publickey password"|any) return 0 ;; *) return 1 ;; esac ;;
        ROOT) case "$2" in no|yes|prohibit-password|forced-commands-only) return 0 ;; *) return 1 ;; esac ;;
        PASS|X11) [ "$2" = yes ] || [ "$2" = no ] ;;
        LOG) case "$2" in QUIET|FATAL|ERROR|INFO|VERBOSE|DEBUG) return 0 ;; *) return 1 ;; esac ;;
        USERS) [ -n "$2" ] && [[ "$2" != *"#"* ]] ;;
    esac
}

# Разбор одной строки конфига из генератора (например: Port 45325).
parse_line() {
    local line="$1" key val var
    line="${line%$'\r'}"; line="${line#"${line%%[![:space:]]*}"}"
    case "$line" in ""|\#*) return ;; esac
    key="${line%%[[:space:]=]*}"; val="${line#"$key"}"
    val="${val#"${val%%[![:space:]=]*}"}"; val="${val%"${val##*[![:space:]]}"}"
    case "${key,,}" in
        port) var=PORT ;; authenticationmethods) var=AUTH ;; permitrootlogin) var=ROOT ;;
        passwordauthentication) var=PASS ;; loglevel) var=LOG ;; x11forwarding) var=X11 ;;
        allowusers) var=USERS ;;
        *) r_warn "Директива $key не поддерживается скриптом: пропущена"; return ;;
    esac
    printf -v "$var" '%s' "$val"; GOT=1
}

# ask ПЕРЕМЕННАЯ "подсказка" "значение по умолчанию"
ask() {
    local var="$1" label="$2" def="$3" ans
    while true; do
        if [ "$TUI_ACTIVE" -eq 1 ]; then
            TOP_TITLE="Пошаговый ввод"
            PANEL=("${ANS_L[@]}" "N|" "C|$label" "D|По умолчанию: ${def:-пусто}. Enter: оставить, «-»: пропустить."); draw_top
            footer_prompt "Значение" ans || return 1
        else read -r -p "$label [${def:-пусто}]: " ans </dev/tty || return 1; fi
        [ -z "$ans" ] && ans="$def"
        [ "$ans" = "-" ] && ans=""
        if [ -z "$ans" ] || valid "$var" "$ans"; then printf -v "$var" '%s' "$ans"; ANS_L+=("N|$var: ${ans:--}"); return 0; fi
        if [ "$TUI_ACTIVE" -eq 1 ]; then log_add Y "Недопустимое значение для $var, введите снова"
        else echo "  Недопустимое значение, попробуйте ещё раз."; fi
    done
}

if ! { : </dev/tty; } 2>/dev/null; then r_fail "Нужен интерактивный терминал для ввода данных"; finish; fi
tui_start
if [ "$TUI_ACTIVE" -eq 1 ]; then tui_paste
else
    echo "${B}Вставьте конфигурацию из генератора${N} (все строки сразу, вида Port 45325),"
    echo "затем пустую строку. Либо сразу нажмите Enter для ввода по шагам."
    while IFS= read -r line </dev/tty; do [ -z "$line" ] && break; parse_line "$line"; done
fi

if [ "$GOT" -eq 0 ]; then
    [ "$TUI_ACTIVE" -eq 0 ] && { echo; echo "Пошаговый ввод. Enter: оставить значение в скобках, «-»: не трогать директиву."; }
    ask PORT  "Port, порт SSH (1-65535)" "45325" || finish
    ask AUTH  "AuthenticationMethods (publickey | publickey,password | publickey password | any)" "publickey" || finish
    ask ROOT  "PermitRootLogin (no | prohibit-password | forced-commands-only | yes)" "no" || finish
    ask PASS  "PasswordAuthentication (yes | no)" "no" || finish
    ask LOG   "LogLevel (QUIET | FATAL | ERROR | INFO | VERBOSE | DEBUG)" "VERBOSE" || finish
    ask X11   "X11Forwarding (yes | no)" "no" || finish
    ask USERS "AllowUsers, имена через пробел" "${SUDO_USER:-}" || finish
else
    LOG="${LOG^^}"
    for v in PORT AUTH ROOT PASS LOG X11 USERS; do
        [ -z "${!v}" ] || valid "$v" "${!v}" || r_fail "Недопустимое значение для $v: «${!v}»"
    done
    [ "${#FAIL[@]}" -gt 0 ] && finish
fi
[ -n "$PORT" ] && PORT=$((10#$PORT))

SUM=("Port|${PORT:--}" "AuthenticationMethods|${AUTH:--}" "PermitRootLogin|${ROOT:--}" "PasswordAuthentication|${PASS:--}" "LogLevel|${LOG:--}" "X11Forwarding|${X11:--}" "AllowUsers|${USERS:--}")
if [ "$TUI_ACTIVE" -eq 1 ]; then
    PANEL=(); for p in "${SUM[@]}"; do PANEL+=("N|${p%%|*}: ${p#*|}"); done
    TOP_TITLE="Будут применены значения"; draw_top
else
    echo; echo "${B}Будут применены значения:${N}"
    for p in "${SUM[@]}"; do printf '  %-24s %s\n' "${p%%|*}" "${p#*|}"; done; echo
fi

# Защита от потери доступа: у разрешённых пользователей должны быть ключи.
if [ -n "$USERS" ] && [ "$FORCE" -eq 0 ] && { [ "$PASS" = "no" ] || [ "$AUTH" = "publickey" ]; }; then
    set -f
    for u in $USERS; do
        case "$u" in *[*?@!]*) continue ;; esac
        home=$(getent passwd "$u" | cut -d: -f6)
        if [ -z "$home" ]; then r_fail "Пользователь $u не существует в системе"
        elif [ -s "$home/.ssh/authorized_keys" ]; then r_same "У $u найден файл authorized_keys"
        else r_fail "У $u нет ключей в $home/.ssh/authorized_keys: вход станет невозможен (нестандартный AuthorizedKeysFile: запустите с --force)"; fi
    done
    set +f
fi

if [ -n "$ROOT" ] && [ "$ROOT" != "no" ] && [ -n "$USERS" ]; then
    case " $USERS " in *" root "*|*" root@"*) ;; *) r_warn "Вход root разрешён в PermitRootLogin, но root не указан в AllowUsers: войти он не сможет" ;; esac
fi
[ "$ROOT" = "yes" ] && r_warn "PermitRootLogin yes разрешает вход root по паролю; безопаснее prohibit-password"
[ "${#FAIL[@]}" -gt 0 ] && finish

# ---------- Поиск и замена директив ----------
WORK=$(mktemp)
cp "$FILE" "$WORK"

# apply ИМЯ ЗНАЧЕНИЕ ОСТАВЛЯТЬ_ДУБЛИ(1/0)
# Работает только вне блоков Match: активная строка заменяется, закомментированная
# (#Имя ...) раскрывается, отсутствующая добавляется перед первым Match или в конец.
apply() {
    local name="$1" value="$2" keep="$3" status code old dups
    [ -n "$value" ] || { r_same "$name: значение не задано, директива пропущена"; return; }
    status=$(awk -v n="$name" -v v="$value" -v keep="$keep" -v out="$WORK.new" '
        { L[NR] = $0 }
        END {
            ln = tolower(n); fm = 0
            for (i = 1; i <= NR; i++) { t = L[i]; sub(/^[ \t]+/, "", t); if (tolower(t) ~ /^match[ \t]/) { fm = i; break } }
            lim = fm ? fm - 1 : NR; fa = 0; fc = 0; nd = 0
            for (i = 1; i <= lim; i++) {
                t = L[i]; sub(/^[ \t]+/, "", t); lt = tolower(t)
                if (lt ~ ("^" ln "[ \t=]")) { if (!fa) fa = i; else { dup[i] = 1; nd++ } }
                else if (lt ~ ("^#[ \t]*" ln "[ \t=]")) { if (!fc) fc = i }
            }
            code = ""; old = ""; ins = 0
            if (fa) {
                t = L[fa]; sub(/^[ \t]+/, "", t); old = substr(t, length(n) + 1)
                sub(/^[ \t=]+/, "", old); sub(/[ \t]+$/, "", old); gsub(/[ \t]+/, " ", old)
                if (old == v) code = "SAME"; else { L[fa] = n " " v; code = "CHANGED" }
            } else if (fc) { L[fc] = n " " v; code = "ACTIVATED" }
            else { code = "ADDED"; ins = fm ? fm : NR + 1 }
            if (!keep) for (i in dup) L[i] = "# [ssh-apply] " L[i]
            for (i = 1; i <= NR + 1; i++) {
                if (code == "ADDED" && i == ins) print n " " v > out
                if (i <= NR) print L[i] > out
            }
            close(out)
            print code "|" old "|" nd
        }' "$WORK") || { r_fail "$name: ошибка при обработке файла"; return; }
    IFS='|' read -r code old dups <<<"$status"
    mv "$WORK.new" "$WORK"
    case "$code" in
        SAME)      r_same "$name $value: уже установлено" ;;
        CHANGED)   r_done "$name: было «$old», стало «$value»" ;;
        ACTIVATED) r_done "$name $value: найдена закомментированная строка, раскомментирована" ;;
        ADDED)     r_done "$name $value: в файле не найдено, добавлено" ;;
    esac
    if [ "${dups:-0}" -gt 0 ]; then
        if [ "$keep" = "1" ]; then r_warn "$name: в файле ещё $dups строк(и) с этой директивой, оставлены как есть (сервер применит и их)"
        else r_done "$name: $dups дублирующих строк закомментировано"; fi
    fi
}

apply Port "$PORT" 1
apply AuthenticationMethods "$AUTH" 0
apply PermitRootLogin "$ROOT" 0
apply PasswordAuthentication "$PASS" 0
apply LogLevel "$LOG" 0
apply X11Forwarding "$X11" 0
apply AllowUsers "$USERS" 1

# ---------- Подготовка порта ----------
prep_port() {
    [ -n "$PORT" ] && [ "$PORT" != "22" ] || return 0
    if command -v getenforce >/dev/null 2>&1 && [ "$(getenforce)" = "Enforcing" ]; then
        if command -v semanage >/dev/null 2>&1; then
            if semanage port -l | awk '$1=="ssh_port_t"' | grep -qw "$PORT"; then r_same "SELinux: порт $PORT уже разрешён"
            elif semanage port -a -t ssh_port_t -p tcp "$PORT" 2>/dev/null; then r_done "SELinux: порт $PORT добавлен в ssh_port_t"
            else r_fail "SELinux: не удалось добавить порт $PORT (semanage port -a -t ssh_port_t -p tcp $PORT)"; fi
        else r_warn "SELinux включён, но semanage не найден: разрешите порт $PORT вручную"; fi
    fi
    if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "^Status: active"; then
        if ufw allow "$PORT/tcp" >/dev/null 2>&1; then r_done "ufw: порт $PORT/tcp открыт"
        else r_fail "ufw: не удалось открыть порт $PORT/tcp"; fi
    elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        if firewall-cmd --permanent --add-port="$PORT/tcp" >/dev/null 2>&1 && firewall-cmd --reload >/dev/null 2>&1; then r_done "firewalld: порт $PORT/tcp открыт"
        else r_fail "firewalld: не удалось открыть порт $PORT/tcp"; fi
    else r_warn "ufw и firewalld не найдены: проверьте правила iptables/nftables вручную"; fi
    r_warn "Если у хостинга есть внешний файрвол (security group), откройте порт $PORT/tcp и там"
}

# ---------- Проверка итоговых значений ----------
verify() {
    local T pair k w eff ok=0 total=0 who
    T=$("$SSHD" -T -f "$FILE" 2>/dev/null)
    [ -n "$T" ] || { r_warn "sshd -T не вернул данные: итоговые значения не проверены"; return; }
    for pair in "port|$PORT" "authenticationmethods|$AUTH" "permitrootlogin|$ROOT" "passwordauthentication|$PASS" "loglevel|$LOG" "x11forwarding|$X11" "allowusers|$USERS"; do
        k=${pair%%|*}; w=${pair#*|}; [ -n "$w" ] || continue
        total=$((total + 1))
        eff=$(awk -v k="$k" 'tolower($1)==k{$1="";print}' <<<"$T" | xargs echo | tr 'A-Z' 'a-z')
        w=$(printf '%s' "$w" | xargs echo | tr 'A-Z' 'a-z')
        if [ "$eff" = "$w" ]; then ok=$((ok + 1))
        else
            who=$(grep -iHnE "^[[:space:]]*$k[[:space:]=]" /etc/ssh/sshd_config.d/*.conf 2>/dev/null | head -2 | tr '\n' ' ')
            r_warn "sshd -T: $k = «$eff», а нужно «$w». ${who:+Возможная причина: $who}${who:-Проверьте блоки Match и Include}"
        fi
    done
    r_same "Итоговые значения (sshd -T) совпадают с желаемыми: $ok из $total"
}

# ---------- Запись и применение ----------
if cmp -s "$FILE" "$WORK"; then
    r_same "Файл уже соответствует настройкам, записывать нечего"
else
    if [ "$TUI_ACTIVE" -eq 1 ]; then
        PANEL=(); while IFS= read -r l; do
            case "$l" in +*) k=G ;; -*) k=R ;; @@*) k=C ;; *) k=N ;; esac; PANEL+=("$k|$l")
        done < <(diff -u "$FILE" "$WORK" | tail -n +3)
        TOP_TITLE="Изменения в $FILE"; draw_top
    else echo "${B}Изменения в $FILE:${N}"; diff -u "$FILE" "$WORK" | tail -n +3; echo; fi
    if err=$("$SSHD" -t -f "$WORK" 2>&1); then r_same "Проверка sshd -t: конфигурация корректна"
    else r_fail "sshd -t отклонил новую конфигурацию, файл не изменён: $err"; finish; fi

    [ "$DRY" -eq 1 ] && { r_warn "Режим --dry-run: файл не изменён"; finish; }

    if [ "$YES" -eq 0 ]; then
        ans=n
        if [ "$TUI_ACTIVE" -eq 1 ]; then footer_prompt "Применить изменения? [y/N]" ans
        elif [ -r /dev/tty ]; then read -r -p "Применить изменения? [y/N] " ans </dev/tty; fi
        case "$ans" in y|Y|yes|да) ;; *) r_warn "Отменено пользователем: файл не изменён"; finish ;; esac
    fi

    BAK="$FILE.bak.$(date +%Y%m%d-%H%M%S)"
    cp -a "$FILE" "$BAK" || { r_fail "Не удалось создать резервную копию"; BAK=""; finish; }
    r_done "Резервная копия: $BAK"
    cat "$WORK" > "$FILE" || { r_fail "Не удалось записать $FILE"; finish; }
    r_done "Файл $FILE обновлён"

    prep_port
    if reload_ssh; then
        r_done "Служба sshd перезагружена (открытые сессии не прерваны)"
        if [ -n "$PORT" ]; then
            sleep 1
            if ! command -v ss >/dev/null 2>&1; then r_warn "Утилита ss не найдена: проверьте вручную, что порт $PORT слушается"
            elif ss -ltn | awk '{print $4}' | grep -Eq "[:.]$PORT$"; then r_done "Порт $PORT слушается"
            else r_fail "Порт $PORT не слушается после перезагрузки (на Ubuntu с ssh.socket порт задаётся в сокете)"; rollback; fi
        fi
    else
        r_fail "Не удалось перезагрузить службу sshd"; rollback
    fi
fi

[ "${#FAIL[@]}" -eq 0 ] && verify
finish

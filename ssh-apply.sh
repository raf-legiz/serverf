#!/usr/bin/env bash
# RAF DOCS: находит директивы в sshd_config, заменяет значения и выводит отчёт.
# Скрипт сам спросит значения: вставьте конфиг из генератора или введите по шагам.
# Запуск: sudo bash ssh-apply.sh [--dry-run] [--yes] [--force] [--file ПУТЬ]
#   --dry-run  показать изменения, ничего не записывая
#   --yes      не спрашивать подтверждение
#   --force    не проверять наличие ключей у пользователей
#   Пустое значение или «-» при вводе: директиву не трогать.

PORT=""; AUTH=""; ROOT=""; PASS=""; LOG=""; X11=""; USERS=""; GOT=0

FILE=/etc/ssh/sshd_config
SSHD="${SSHD:-$(command -v sshd || echo /usr/sbin/sshd)}"
DRY=0; YES=0; FORCE=0
while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) DRY=1 ;;
        --yes|-y) YES=1 ;;
        --force) FORCE=1 ;;
        --file) shift; FILE="${1:-}" ;;
        *) echo "Неизвестный параметр: $1"; exit 2 ;;
    esac
    shift
done

if [ -t 1 ]; then G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; B=$'\e[1m'; N=$'\e[0m'
else G=""; Y=""; R=""; B=""; N=""; fi

DONE=(); SAME=(); WARN=(); FAIL=(); BAK=""
r_done() { DONE+=("$1"); }
r_same() { SAME+=("$1"); }
r_warn() { WARN+=("$1"); }
r_fail() { FAIL+=("$1"); }

finish() {
    local m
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
        read -r -p "$label [${def:-пусто}]: " ans </dev/tty || return 1
        [ -z "$ans" ] && ans="$def"
        [ "$ans" = "-" ] && ans=""
        if [ -z "$ans" ] || valid "$var" "$ans"; then printf -v "$var" '%s' "$ans"; return 0; fi
        echo "  Недопустимое значение, попробуйте ещё раз."
    done
}

if ! { : </dev/tty; } 2>/dev/null; then r_fail "Нужен интерактивный терминал для ввода данных"; finish; fi
echo "${B}Вставьте конфигурацию из генератора${N} (строки вида Port 45325),"
echo "затем пустую строку. Либо сразу нажмите Enter для ввода по шагам."
while IFS= read -r line </dev/tty; do [ -z "$line" ] && break; parse_line "$line"; done

if [ "$GOT" -eq 0 ]; then
    echo; echo "Пошаговый ввод. Enter: оставить значение в скобках, «-»: не трогать директиву."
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

echo; echo "${B}Будут применены значения:${N}"
printf '  %-24s %s\n' Port "${PORT:--}" AuthenticationMethods "${AUTH:--}" PermitRootLogin "${ROOT:--}" \
    PasswordAuthentication "${PASS:--}" LogLevel "${LOG:--}" X11Forwarding "${X11:--}" AllowUsers "${USERS:--}"
echo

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
WORK=$(mktemp); trap 'rm -f "$WORK" "$WORK.new"' EXIT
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
    echo "${B}Изменения в $FILE:${N}"; diff -u "$FILE" "$WORK" | tail -n +3; echo
    if err=$("$SSHD" -t -f "$WORK" 2>&1); then r_same "Проверка sshd -t: конфигурация корректна"
    else r_fail "sshd -t отклонил новую конфигурацию, файл не изменён: $err"; finish; fi

    [ "$DRY" -eq 1 ] && { r_warn "Режим --dry-run: файл не изменён"; finish; }

    if [ "$YES" -eq 0 ]; then
        ans=n
        [ -r /dev/tty ] && read -r -p "Применить изменения? [y/N] " ans </dev/tty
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

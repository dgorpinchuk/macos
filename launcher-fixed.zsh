# ============================================================
# Quick Menu 3.5
# macOS · zsh · fzf
# ============================================================

# Configuration
typeset -g _LAUNCHER_VPN_UDP="$HOME/ya_vpn/udpstart.sh"
typeset -g _LAUNCHER_VPN_TCP="$HOME/ya_vpn/tcpstart.sh"

# ============================================================
# UI helpers
# ============================================================

_launcher_select() {
  fzf \
    --height=80% \
    --layout=reverse \
    --border=rounded \
    --no-sort \
    --delimiter='|' \
    --with-nth=2 \
    --prompt='❯ ' \
    --header="$1 · Enter: выбрать · Esc: назад" \
    --info=inline
}

# Menu items are specified as key|title|description.
# Column width follows the longest title automatically.
_launcher_format_items() {
  local entry key rest title description
  local max_width=0
  local -a entries=("$@")

  for entry in "${entries[@]}"; do
    rest="${entry#*|}"
    title="${rest%%|*}"
    (( ${#title} > max_width )) && max_width=${#title}
  done
  (( max_width += 2 ))

  for entry in "${entries[@]}"; do
    key="${entry%%|*}"
    rest="${entry#*|}"
    title="${rest%%|*}"
    description="${rest#*|}"
    printf '%s|%-*s· %s\n' "$key" "$max_width" "$title" "$description"
  done
}

# ============================================================
# Dynamic statuses
# ============================================================

_launcher_git_status() {
  local root branch
  root=$(git rev-parse --show-toplevel 2>/dev/null) || {
    print -r -- "не в репозитории"
    return
  }
  branch=$(git symbolic-ref --quiet --short HEAD 2>/dev/null)
  [[ -n "$branch" ]] || branch="detached HEAD"
  print -r -- "${root:t} · $branch"
}

# ============================================================
# Ollama model management
# ============================================================

# Return installed model names from Ollama's local model list.
_launcher_ollama_installed() {
  local output
  output=$(ollama list 2>/dev/null) || {
    print -r -- "Не удалось получить список установленных моделей Ollama." >&2
    return 1
  }
  print -r -- "$output" | awk 'NR > 1 && NF { print $1 }'
}

# Interactive model picker: the first column is the returned model name;
# the second column makes the model name visible with _launcher_select.
_launcher_ollama_pick() {
  local kind="$1" title="$2" output selected model
  local -a models choices

  case "$kind" in
    installed) output=$(_launcher_ollama_installed) || return 1 ;;
    loaded) output=$(_launcher_ollama_loaded) || return 1 ;;
    *) return 1 ;;
  esac

  if [[ -z "$output" ]]; then
    if [[ "$kind" == installed ]]; then
      print -r -- "Установленных моделей нет."
    else
      print -r -- "Загруженных моделей нет."
    fi
    return 1
  fi

  models=("${(@f)output}")
  for model in "${models[@]}"; do
    choices+=("$model|$model")
  done

  selected=$(printf '%s\n' "${choices[@]}" | _launcher_select "$title") || return 1
  REPLY="${selected%%|*}"
  return 0
}

# Names are taken only from currently loaded models, not the installed list.
_launcher_ollama_loaded() {
  local output
  output=$(ollama ps 2>/dev/null) || {
    print -r -- "Не удалось получить список загруженных моделей Ollama." >&2
    return 1
  }
  print -r -- "$output" | awk 'NR > 1 && NF { print $1 }'
}

_launcher_ollama_stop() {
  local mode="$1" model output
  local -a models
  output=$(_launcher_ollama_loaded) || return 1
  [[ -n "$output" ]] && models=("${(@f)output}")

  if (( ${#models} == 0 )); then
    print -r -- "Загруженных моделей нет."
    return 0
  fi

  if [[ "$mode" == one ]]; then
    _launcher_ollama_pick loaded "Выгрузить модель" || return 0
    model="$REPLY"
    print -r -- "Выгружаю: $model"
    ollama stop "$model"
    return $?
  fi

  print -r -- "Загруженные модели:"
  printf '  %s\n' "${models[@]}"
  _launcher_prompt "Выгрузить все ${#models} моделей? [y/n]" yesno || return 0
  [[ "$REPLY" == yes ]] || return 0

  for model in "${models[@]}"; do
    print -r -- "Выгружаю: $model"
    ollama stop "$model" || print -r -- "Ошибка выгрузки: $model" >&2
  done
  print -r -- "Текущие загруженные модели:"
  ollama ps
}

# Install a model by its Ollama registry name. The CLI takes a model name,
# not a local file path; arbitrary shell input is never evaluated.
_qm_ollama_pull() {
  local model
  while true; do
    _launcher_prompt 'Модель для установки (например, qwen3:8b)' || return 10
    model="$REPLY"
    if [[ "$model" =~ '^[A-Za-z0-9][A-Za-z0-9._:/-]*$' ]]; then
      break
    fi
    print -r -- 'Недопустимое имя модели. Пример: qwen3:8b или library/model:tag.'
  done
  print -r -- "Загружаю модель: $model"
  ollama pull "$model"
}

# Delete a locally installed model only after explicit confirmation.
# Returns 0 only if model deletion succeeded, 1 if cancelled/failed.
_qm_ollama_remove_model() {
  local model="$1"
  print -r -- "Удалить локальную модель: $model"
  print -r -- 'Это удалит модель с диска, а не просто выгрузит её из памяти.'
  _launcher_prompt 'Подтвердить удаление? [y/n]' yesno || return 1
  [[ "$REPLY" == yes ]] || return 1
  ollama rm "$model"
}

# ============================================================
# Corporate VPN
# ============================================================

_launcher_vpn_start() {
  local protocol="$1" script
  case "$protocol" in
    udp) script="$_LAUNCHER_VPN_UDP" ;;
    tcp) script="$_LAUNCHER_VPN_TCP" ;;
    *) print -r -- "Неизвестный протокол VPN"; return 1 ;;
  esac

  if [[ ! -f "$script" ]]; then
    print -r -- "VPN-скрипт не найден: $script"
    return 1
  fi

  print -r -- "Yandex VPN · ${protocol:u}"
  print -r -- "Запуск: $script"
  print
  bash "$script"
}

# ============================================================
# Navigation and input helpers
# ============================================================

# Return values from _qm_after: 10=repeat, 11=submenu, 12=main, 13=exit
_qm_after() {
  # Keep command output visible: do not cover it with another fzf window.
  local key
  while true; do
    print
    print -n -- 'Enter / Esc — на уровень назад · r — повтор · m — главное меню · q — выход: '
    read -rsk 1 key || { print; return 11; }
    print
    case "$key" in
      ''|$'\n'|$'\r'|$'\e') return 11 ;;
      r|R|к|К) return 10 ;;
      m|M|ь|Ь) return 12 ;;
      q|Q|й|Й) return 13 ;;
      *) print -r -- 'Нажми Enter, r, m или q.' ;;
    esac
  done
}

# Mandatory input. Ctrl+C / Ctrl+D cancels this operation.
_launcher_prompt() {
  local label="$1" kind="${2:-text}" value minimum maximum
  while true; do
    read -r "value?$label: " || return 130
    if [[ -z "${value//[[:space:]]/}" ]]; then
      print -r -- 'Введите значение (Ctrl+C — отмена).'
      continue
    fi
    case "$kind" in
      port)
        if [[ "$value" != <-> ]] || (( value < 1 || value > 65535 )); then
          print -r -- 'TCP-порт: от 1 до 65535.'
          continue
        fi ;;
      url)
        if [[ "$value" != http://* && "$value" != https://* ]]; then
          print -r -- 'Нужен полный URL с http:// или https://.'
          continue
        fi ;;
      passwordlen|tokenbytes|httpcode)
        if [[ "$value" != <-> ]]; then
          print -r -- 'Введите целое число.'
          continue
        fi
        minimum=8 maximum=256
        [[ "$kind" == tokenbytes ]] && maximum=128
        [[ "$kind" == httpcode ]] && { minimum=100; maximum=599; }
        if (( value < minimum || value > maximum )); then
          print -r -- "Допустимый диапазон: $minimum–$maximum."
          continue
        fi ;;
      timestamp)
        if [[ "$value" != <-> && "$value" != -<-> ]]; then
          print -r -- 'Введите Unix timestamp в секундах.'
          continue
        fi ;;
      chmod)
        if [[ "$value" != [0-7][0-7][0-7] ]]; then
          print -r -- 'Введите права из трёх восьмеричных цифр (например, 755).'
          continue
        fi ;;
      yesno)
        case "${value:l}" in
          y|yes|д|да) REPLY=yes; return 0 ;;
          n|no|н|нет) REPLY=no; return 0 ;;
          *) print -r -- 'Введите y или n (Ctrl+C — отмена).'; continue ;;
        esac ;;
    esac
    REPLY="$value"
    return 0
  done
}

# Local history; values from network prompts only (no passwords).
# Reuse a value with fzf, or choose "Ввести новый". Esc returns to action menu.
typeset -g _QM_HISTORY_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/quick-menu"
typeset -ga _QM_LAST_NETWORK_CMD=()
typeset -g _QM_LAST_NETWORK_DESC=''

_qm_history_save() {
  local kind="$1" value="$2" file tmp
  [[ -n "$value" && "$value" != *$'\n'* && "$value" != *$'\r'* ]] || return 0
  mkdir -p -m 700 -- "$_QM_HISTORY_DIR" 2>/dev/null || return 0
  chmod 700 "$_QM_HISTORY_DIR" 2>/dev/null
  file="$_QM_HISTORY_DIR/$kind.txt"
  tmp=$(mktemp "$_QM_HISTORY_DIR/.history.XXXXXX") || return 0
  {
    print -r -- "$value"
    [[ ! -f "$file" ]] || grep -Fvx -- "$value" "$file" 2>/dev/null
  } | head -n 20 > "$tmp"
  chmod 600 "$tmp" 2>/dev/null
  mv -f "$tmp" "$file"
}

_qm_history_input() {
  local kind="$1" label="$2" validation="${3:-text}"
  local file="$_QM_HISTORY_DIR/$kind.txt" selected value
  local -a entries
  if [[ -s "$file" ]]; then
    entries=('new|Ввести новый адрес / значение')
    local line
    while IFS= read -r line; do
      [[ -n "$line" ]] && entries+=("history|$line")
    done < "$file"
    selected=$(printf '%s\n' "${entries[@]}" | _launcher_select "$label · история") || return 10
    if [[ "${selected%%|*}" == history ]]; then
      REPLY="${selected#*|}"
      _qm_history_save "$kind" "$REPLY"
      return 0
    fi
  fi
  _launcher_prompt "$label" "$validation" || return 10
  value="$REPLY"
  _qm_history_save "$kind" "$value"
  REPLY="$value"
}

# The command is an array, not eval; repeats retain the original arguments.
_qm_network_exec() {
  [[ ${#_QM_LAST_NETWORK_CMD[@]} -gt 0 ]] || return 1
  print -r -- "▸ $_QM_LAST_NETWORK_DESC"
  print
  "${_QM_LAST_NETWORK_CMD[@]}"
}

# ============================================================
# Network tools
# ============================================================

_qm_net_info_pick() {
  local kind="$1" selected output line
  local -a entries
  entries=('all|Показать все')
  case "$kind" in
    interfaces)
      output=$(ifconfig -l 2>/dev/null) || return 10
      local device
      for device in ${(z)output}; do
        [[ -n "$device" ]] && entries+=("$device|$device")
      done ;;
    services)
      output=$(networksetup -listallnetworkservices 2>/dev/null) || return 10
      while IFS= read -r line; do
        [[ -z "$line" || "$line" == An\ asterisk* ]] && continue
        entries+=("$line|$line")
      done <<< "$output" ;;
  esac
  selected=$(printf '%s\n' "${entries[@]}" | _launcher_select 'Network Info · выбрать') || return 10
  REPLY="${selected%%|*}"
}

_qm_network_prepare_core() {
  local section="$1" selected mode target server record port url
  case "$section" in
    ping)
      selected=$(printf '%s\n' \
        '4|4 пакета' '10|10 пакетов' \
        'continuous|Непрерывно (Ctrl+C — остановить)' \
        'ipv6|IPv6 — 4 пакета' | _launcher_select 'Ping') || return 10
      mode="${selected%%|*}"
      _qm_history_input hosts 'IP или домен' || return 20
      target="$REPLY"
      case "$mode" in
        4) _QM_LAST_NETWORK_CMD=(ping -c 4 "$target") ;;
        10) _QM_LAST_NETWORK_CMD=(ping -c 10 "$target") ;;
        continuous) _QM_LAST_NETWORK_CMD=(ping "$target") ;;
        ipv6) _QM_LAST_NETWORK_CMD=(ping6 -c 4 "$target") ;;
      esac ;;
    dns)
      selected=$(printf '%s\n' \
        'dig|dig — полный ответ' 'short|dig — краткий ответ' \
        'type|Выбрать тип записи' 'cloudflare|Cloudflare · 1.1.1.1' \
        'google|Google · 8.8.8.8' 'custom|Указать DNS-сервер' \
        'trace|dig +trace — делегирование' \
        'nslookup|nslookup — стандартный запрос' \
        'reverse|Обратный DNS — PTR' | _launcher_select 'DNS Lookup') || return 10
      mode="${selected%%|*}"
      if [[ "$mode" == type ]]; then
        selected=$(printf '%s\n' A AAAA MX TXT NS CNAME SOA CAA SRV |
          awk '{ print $0 "|" $0 }' | _launcher_select 'Тип DNS-записи') || return 20
        record="${selected%%|*}"
      fi
      _qm_history_input hosts 'Домен или IP' || return 20
      target="$REPLY"
      if [[ "$mode" == custom ]]; then
        _qm_history_input dns 'DNS-сервер' || return 20
        server="$REPLY"
      fi
      case "$mode" in
        dig) _QM_LAST_NETWORK_CMD=(dig "$target") ;;
        short) _QM_LAST_NETWORK_CMD=(dig +short "$target") ;;
        type) _QM_LAST_NETWORK_CMD=(dig "$target" "$record") ;;
        cloudflare) _QM_LAST_NETWORK_CMD=(dig @1.1.1.1 "$target") ;;
        google) _QM_LAST_NETWORK_CMD=(dig @8.8.8.8 "$target") ;;
        custom) _QM_LAST_NETWORK_CMD=(dig "@$server" "$target") ;;
        trace) _QM_LAST_NETWORK_CMD=(dig +trace "$target") ;;
        nslookup) _QM_LAST_NETWORK_CMD=(nslookup "$target") ;;
        reverse) _QM_LAST_NETWORK_CMD=(dig -x "$target") ;;
      esac ;;
    trace)
      selected=$(printf '%s\n' \
        'default|Стандартный traceroute' \
        'fast|До 12 переходов, короткий тайм-аут' \
        'icmp|ICMP traceroute' 'ipv6|IPv6 traceroute' |
        _launcher_select 'Traceroute') || return 10
      mode="${selected%%|*}"
      _qm_history_input hosts 'IP или домен' || return 20
      target="$REPLY"
      case "$mode" in
        default) _QM_LAST_NETWORK_CMD=(traceroute "$target") ;;
        fast) _QM_LAST_NETWORK_CMD=(traceroute -m 12 -w 1 "$target") ;;
        icmp) _QM_LAST_NETWORK_CMD=(traceroute -I "$target") ;;
        ipv6) _QM_LAST_NETWORK_CMD=(traceroute6 "$target") ;;
      esac ;;
    http)
      selected=$(printf '%s\n' \
        'headers|HTTP-заголовки' 'verbose|Подробный HTTP / TLS' \
        'timing|Время DNS / TCP / TLS / HTTP' \
        'status|HTTP-код ответа' 'redirect|Цепочка редиректов' |
        _launcher_select 'HTTP / HTTPS') || return 10
      mode="${selected%%|*}"
      _qm_history_input urls 'URL (https://...)' url || return 20
      url="$REPLY"
      case "$mode" in
        headers) _QM_LAST_NETWORK_CMD=(curl -I -L --max-time 20 -- "$url") ;;
        verbose) _QM_LAST_NETWORK_CMD=(curl -v -o /dev/null --max-time 20 -- "$url") ;;
        timing) _QM_LAST_NETWORK_CMD=(curl -L -sS -o /dev/null --max-time 20 -w $'DNS: %{time_namelookup}s\nTCP: %{time_connect}s\nTLS: %{time_appconnect}s\nFirst byte: %{time_starttransfer}s\nTotal: %{time_total}s\nHTTP: %{http_code}\n' -- "$url") ;;
        status) _QM_LAST_NETWORK_CMD=(curl -L -sS -o /dev/null --max-time 20 -w 'HTTP %{http_code}\n' -- "$url") ;;
        redirect) _QM_LAST_NETWORK_CMD=(curl -IL --max-time 20 -- "$url") ;;
      esac ;;
    port)
      _qm_history_input hosts 'IP или домен' || return 20
      target="$REPLY"
      selected=$(printf '%s\n' \
        '443|443 · HTTPS' '80|80 · HTTP' '22|22 · SSH' \
        '53|53 · DNS (TCP)' '3306|3306 · MySQL' \
        '5432|5432 · PostgreSQL' '6379|6379 · Redis' \
        '8080|8080 · HTTP alternative' 'custom|Ввести другой порт' |
        _launcher_select 'TCP · порт') || return 20
      port="${selected%%|*}"
      if [[ "$port" == custom ]]; then
        _launcher_prompt 'TCP-порт (1–65535)' port || return 20
        port="$REPLY"
      fi
      _QM_LAST_NETWORK_CMD=(nc -G 5 -vz "$target" "$port") ;;
    info)
      selected=$(printf '%s\n' \
        'interfaces|Сетевые интерфейсы' \
        'hardware|Аппаратные сетевые порты' \
        'dns|DNS-конфигурация' 'proxy|Системные прокси' \
        'gateway|Основной шлюз' 'routes|Таблица маршрутизации' \
        'arp|ARP-таблица' 'services|Сетевые службы macOS' |
        _launcher_select 'Network Info') || return 10
      case "${selected%%|*}" in
        interfaces)
          _qm_net_info_pick interfaces || return 20
          if [[ "$REPLY" == all ]]; then
            _QM_LAST_NETWORK_CMD=(ifconfig -a)
          else
            _QM_LAST_NETWORK_CMD=(ifconfig "$REPLY")
          fi ;;
        hardware) _QM_LAST_NETWORK_CMD=(networksetup -listallhardwareports) ;;
        dns) _QM_LAST_NETWORK_CMD=(scutil --dns) ;;
        proxy) _QM_LAST_NETWORK_CMD=(scutil --proxy) ;;
        gateway) _QM_LAST_NETWORK_CMD=(route -n get default) ;;
        routes) _QM_LAST_NETWORK_CMD=(netstat -rn) ;;
        arp) _QM_LAST_NETWORK_CMD=(arp -an) ;;
        services)
          _qm_net_info_pick services || return 20
          if [[ "$REPLY" == all ]]; then
            _QM_LAST_NETWORK_CMD=(networksetup -listallnetworkservices)
          else
            _QM_LAST_NETWORK_CMD=(networksetup -getinfo "$REPLY")
          fi ;;
      esac ;;
    quality)
      _QM_LAST_NETWORK_CMD=(networkQuality) ;;
    *) return 10 ;;
  esac
  _QM_LAST_NETWORK_DESC="${(j: :)_QM_LAST_NETWORK_CMD}"
  return 0
}

# Canceled parameters return to the mode picker, not all the way out.
_qm_network_prepare() {
  local section="$1" rc
  while true; do
    _qm_network_prepare_core "$section"
    rc=$?
    (( rc == 20 )) && continue
    return "$rc"
  done
}

_launcher_network() {
  local selected section rc
  local -a network_items
  while true; do
    network_items=(
      'ping|Ping — доступность узла'
      'dns|DNS — dig / nslookup'
      'trace|Traceroute — маршрут'
      'http|HTTP / HTTPS — диагностика'
      'port|TCP — проверить порт'
      'info|macOS — сетевые параметры'
      'quality|Network Quality — тест соединения'
    )
    (( ${#_QM_LAST_NETWORK_CMD[@]} > 0 )) &&
      network_items=('repeat|Повторить последнюю проверку' "${network_items[@]}")
    selected=$(printf '%s\n' "${network_items[@]}" |
      _launcher_select 'Сетевые утилиты') || return 11
    section="${selected%%|*}"
    if [[ "$section" != repeat ]]; then
      _qm_network_prepare "$section"
      rc=$?
      (( rc == 10 )) && continue
      (( rc != 0 )) && continue
    fi
    while true; do
      _qm_network_exec
      _qm_after
      rc=$?
      case "$rc" in
        10) continue ;; # Run same command with its original parameters
        11) break ;;    # Network tools submenu
        12|13) return "$rc" ;;
      esac
    done
  done
}

_launcher_devtools_python() {
  local operation="$1" value="${2:-}"
  if ! command -v python3 >/dev/null 2>&1; then
    print -r -- "Требуется python3."
    return 1
  fi

  python3 - "$operation" "$value" <<'PYTHON'
import base64
import hashlib
import html
import http
import json
import re
import secrets
import string
import subprocess
import sys
import uuid
from datetime import datetime, timezone
from urllib.parse import quote, unquote

op, arg = sys.argv[1:3]

def clipboard():
    try:
        return subprocess.check_output(["pbpaste"], text=True)
    except (OSError, subprocess.CalledProcessError) as exc:
        raise ValueError(f"Не удалось прочитать буфер обмена: {exc}")

def result(text, copy=True):
    text = str(text)
    print(text)
    if copy:
        try:
            subprocess.run(["pbcopy"], input=text, text=True, check=True)
            print("\n[Результат скопирован в буфер обмена]", file=sys.stderr)
        except (OSError, subprocess.CalledProcessError):
            print("\n[Не удалось скопировать результат]", file=sys.stderr)

try:
    if op == "uuid":
        result(str(uuid.uuid4()))
    elif op == "password":
        size = int(arg)
        if not 8 <= size <= 256:
            raise ValueError("Длина пароля: от 8 до 256 символов")
        alphabet = string.ascii_letters + string.digits + "!@#$%^&*-_"
        result("".join(secrets.choice(alphabet) for _ in range(size)))
    elif op == "token":
        size = int(arg)
        if not 8 <= size <= 128:
            raise ValueError("Количество байт: от 8 до 128")
        result(secrets.token_hex(size))
    elif op == "port":
        result(secrets.randbelow(65535 - 1024 + 1) + 1024)
        print("[Порт не проверялся на занятость]", file=sys.stderr)
    elif op == "sha256":
        result(hashlib.sha256(clipboard().encode("utf-8")).hexdigest())
    elif op == "sha512":
        result(hashlib.sha512(clipboard().encode("utf-8")).hexdigest())
    elif op == "base64_enc":
        result(base64.b64encode(clipboard().encode("utf-8")).decode("ascii"))
    elif op == "base64_dec":
        raw = base64.b64decode(clipboard().strip(), validate=True)
        result(raw.decode("utf-8"))
    elif op == "url_enc":
        result(quote(clipboard(), safe=""))
    elif op == "url_dec":
        result(unquote(clipboard()))
    elif op == "html_enc":
        result(html.escape(clipboard(), quote=True))
    elif op == "html_dec":
        result(html.unescape(clipboard()))
    elif op == "json_pretty":
        result(json.dumps(json.loads(clipboard()), ensure_ascii=False, indent=2))
    elif op == "json_min":
        result(json.dumps(json.loads(clipboard()), ensure_ascii=False, separators=(",", ":")))
    elif op == "json_check":
        json.loads(clipboard())
        print("JSON корректен. Буфер обмена не изменён.")
    elif op == "jwt":
        parts = clipboard().strip().split(".")
        if len(parts) != 3:
            raise ValueError("Ожидается JWT из трёх частей: header.payload.signature")
        def decode(part):
            raw = base64.urlsafe_b64decode(part + "=" * (-len(part) % 4))
            return json.loads(raw.decode("utf-8"))
        print("JWT — только просмотр. Подпись НЕ проверена.\n")
        print("HEADER:")
        print(json.dumps(decode(parts[0]), ensure_ascii=False, indent=2))
        print("\nPAYLOAD:")
        print(json.dumps(decode(parts[1]), ensure_ascii=False, indent=2))
    elif op == "text_stats":
        data = clipboard()
        print(f"Символов: {len(data)}")
        print(f"Слов: {len(data.split())}")
        print(f"Строк: {len(data.splitlines())}")
        print(f"Байт UTF-8: {len(data.encode('utf-8'))}")
    elif op == "timestamp_now":
        now = datetime.now().astimezone()
        print(f"Unix timestamp: {int(now.timestamp())}")
        print(f"Локальное время: {now.isoformat(timespec='seconds')}")
        print(f"UTC: {now.astimezone(timezone.utc).isoformat(timespec='seconds')}")
    elif op == "timestamp_parse":
        ts = float(arg)
        dt = datetime.fromtimestamp(ts, timezone.utc)
        print(f"Локальное время: {dt.astimezone().isoformat(timespec='seconds')}")
        print(f"UTC: {dt.isoformat(timespec='seconds')}")
    elif op == "http_status":
        code = int(arg)
        try:
            status = http.HTTPStatus(code)
        except ValueError:
            raise ValueError(f"Неизвестный HTTP-код: {code}")
        print(f"{status.value} {status.phrase}\n{status.description}")
    elif op == "chmod":
        if not re.fullmatch(r"[0-7]{3}", arg):
            raise ValueError("Введите три восьмеричные цифры, например 755")
        mapping = ((4, "r"), (2, "w"), (1, "x"))
        symbolic = "".join("".join(c if int(digit) & bit else "-" for bit, c in mapping) for digit in arg)
        print(f"{arg}  ->  {symbolic}")
    else:
        raise ValueError("Неизвестный инструмент")
except (ValueError, UnicodeError, OverflowError, json.JSONDecodeError) as exc:
    print(f"Ошибка: {exc}", file=sys.stderr)
    sys.exit(1)
PYTHON
}


# ============================================================
# Developer tools — keep Quick Menu 2.9 functionality
# ============================================================

_qm_devtool_execute() {
  local action="$1" section="$2" value='' selected
  case "$action" in
    password)
      selected=$(printf '%s\n' \
        '16|16 символов' '24|24 символа' '32|32 символа' \
        '64|64 символа' 'custom|Указать длину' |
        _launcher_select 'Длина пароля') || return 10
      value="${selected%%|*}"
      if [[ "$value" == custom ]]; then
        _launcher_prompt 'Длина пароля (8–256)' passwordlen || return 10
        value="$REPLY"
      fi ;;
    token)
      selected=$(printf '%s\n' \
        '16|16 байт (32 hex-символа)' '32|32 байта (64 hex-символа)' \
        '64|64 байта (128 hex-символов)' 'custom|Указать размер' |
        _launcher_select 'Размер токена') || return 10
      value="${selected%%|*}"
      if [[ "$value" == custom ]]; then
        _launcher_prompt 'Количество случайных байт (8–128)' tokenbytes || return 10
        value="$REPLY"
      fi ;;
    timestamp_parse)
      _launcher_prompt 'Unix timestamp (секунды)' timestamp || return 10
      value="$REPLY" ;;
    http_status)
      selected=$(printf '%s\n' \
        '200|200 OK' '201|201 Created' '204|204 No Content' \
        '301|301 Moved Permanently' '302|302 Found' \
        '304|304 Not Modified' '400|400 Bad Request' \
        '401|401 Unauthorized' '403|403 Forbidden' '404|404 Not Found' \
        '409|409 Conflict' '422|422 Unprocessable Content' \
        '429|429 Too Many Requests' '500|500 Internal Server Error' \
        '502|502 Bad Gateway' '503|503 Service Unavailable' \
        '504|504 Gateway Timeout' 'custom|Ввести другой HTTP-код' |
        _launcher_select 'HTTP-коды') || return 10
      value="${selected%%|*}"
      if [[ "$value" == custom ]]; then
        _launcher_prompt 'HTTP-код (100–599)' httpcode || return 10
        value="$REPLY"
      fi ;;
    chmod)
      selected=$(printf '%s\n' \
        '644|644 · rw-r--r-- (файл)' '600|600 · rw------- (секреты)' \
        '755|755 · rwxr-xr-x (исполняемый файл)' \
        '700|700 · rwx------ (приватный каталог)' \
        '775|775 · rwxrwxr-x (общий каталог)' \
        'custom|Ввести другие права' |
        _launcher_select 'Права chmod') || return 10
      value="${selected%%|*}"
      if [[ "$value" == custom ]]; then
        _launcher_prompt 'Права chmod (например 755)' chmod || return 10
        value="$REPLY"
      fi ;;
  esac
  [[ "$section" == encoding || "$section" == json ]] && print -r -- 'Используется текст из буфера обмена macOS.'
  print
  _launcher_devtools_python "$action" "$value"
  return 0
}

_launcher_devtools() {
  local section selected action rc
  while true; do
    selected=$(printf '%s\n' \
      'generators|Генераторы — UUID, пароли, токены' \
      'encoding|Кодирование и текст — Base64, URL, HTML, SHA' \
      'json|JSON и JWT — форматирование, проверка' \
      'reference|Дата, время и справочники' |
      _launcher_select 'Инструменты разработчика') || return 11
    section="${selected%%|*}"
    while true; do
      case "$section" in
        generators)
          selected=$(printf '%s\n' 'uuid|UUID v4 — сгенерировать' \
            'password|Случайный пароль' 'token|Hex-токен для разработки' \
            'port|Случайный номер порта' | _launcher_select 'Генераторы') || break ;;
        encoding)
          selected=$(printf '%s\n' 'sha256|SHA-256 текста из буфера' \
            'sha512|SHA-512 текста из буфера' \
            'base64_enc|Base64 — кодировать текст' \
            'base64_dec|Base64 — декодировать UTF-8' \
            'url_enc|URL — кодировать текст' 'url_dec|URL — декодировать текст' \
            'html_enc|HTML — экранировать спецсимволы' \
            'html_dec|HTML — восстановить спецсимволы' \
            'text_stats|Статистика текста из буфера' |
            _launcher_select 'Кодирование и текст') || break ;;
        json)
          selected=$(printf '%s\n' 'json_pretty|JSON — красиво форматировать' \
            'json_min|JSON — минифицировать' \
            'json_check|JSON — проверить корректность' \
            'jwt|JWT — прочитать header/payload' |
            _launcher_select 'JSON и JWT') || break ;;
        reference)
          selected=$(printf '%s\n' 'timestamp_now|Текущее время Unix / ISO 8601' \
            'timestamp_parse|Unix timestamp → дата' \
            'http_status|Расшифровать HTTP-код' \
            'chmod|Права chmod: 755 → rwxr-xr-x' |
            _launcher_select 'Дата и справочники') || break ;;
      esac
      action="${selected%%|*}"
      while true; do
        _qm_devtool_execute "$action" "$section"
        rc=$?
        (( rc == 10 )) && break
        _qm_after
        rc=$?
        case "$rc" in
          10) continue ;;
          11) break ;;
          12|13) return "$rc" ;;
        esac
      done
    done
  done
}

# ============================================================
# Git & ADB selectors
# ============================================================

_qm_git_branch_pick() {
  local selected branch
  selected=$(git for-each-ref --format='%(refname:short)|%(refname:short)' refs/heads |
    _launcher_select 'Git · выбрать ветку для просмотра') || return 10
  branch="${selected%%|*}"
  [[ -n "$branch" ]] || return 10
  git log -10 --oneline --decorate "$branch"
}

_qm_git_file_pick() {
  local selected file
  local -a choices
  local line
  while IFS= read -r line; do
    [[ -n "$line" ]] && choices+=("file|$line")
  done < <(git diff --name-only HEAD)
  if (( ${#choices} == 0 )); then
    print -r -- 'Нет изменений отслеживаемых файлов (HEAD).'
    return 0
  fi
  selected=$(printf '%s\n' "${choices[@]}" |
    _launcher_select 'Git · изменённый файл') || return 10
  file="${selected#*|}"
  git diff HEAD -- "$file"
}

_qm_adb_pick() {
  local output selected serial state line
  local -a devices
  if ! command -v adb >/dev/null 2>&1; then
    print -r -- 'Не найден adb.'
    return 10
  fi
  output=$(adb devices -l) || return 10
  while IFS= read -r line; do
    [[ "$line" == *$'\t'device* ]] || continue
    serial="${line%%[[:space:]]*}"
    [[ -n "$serial" ]] && devices+=("$serial|$line")
  done <<< "$output"
  if (( ${#devices} == 0 )); then
    print -r -- 'Нет подключённых устройств в состоянии device.'
    return 10
  fi
  selected=$(printf '%s\n' "${devices[@]}" | _launcher_select 'Android ADB · устройство') || return 10
  REPLY="${selected%%|*}"
  return 0
}

# ============================================================
# Interactive selectors for list-oriented tools
# ============================================================

# All list pickers receive key|human-readable label. No implicit action:
# Esc always backs out to the previous menu.
_qm_ollama_browse() {
  local kind="$1" selected name action rc output line
  local -a entries

  while true; do
    if [[ "$kind" == installed ]]; then
      output=$(ollama list 2>&1) || { print -r -- "$output"; return 0; }
    else
      output=$(ollama ps 2>&1) || { print -r -- "$output"; return 0; }
    fi
    entries=('all|Показать полную таблицу')
    while IFS= read -r line; do
      [[ -n "$line" ]] || continue
      name="${line%%[[:space:]]*}"
      [[ -z "$name" || "$name" == NAME ]] && continue
      entries+=("$name|$line")
    done <<< "$output"

    if (( ${#entries} == 1 )); then
      print -r -- 'Моделей в этом списке нет.'
      return 0
    fi
    selected=$(printf '%s\n' "${entries[@]}" | _launcher_select 'Ollama · выбрать модель') || return 10
    name="${selected%%|*}"
    if [[ "$name" == all ]]; then
      if [[ "$kind" == installed ]]; then ollama list; else ollama ps; fi
      return 0
    fi

    # Esc: action menu -> model list. Enter after execution -> action menu.
    while true; do
      if [[ "$kind" == loaded ]]; then
        selected=$(printf '%s\n' \
          'show|Информация о модели' \
          'stop|Выгрузить модель из памяти' | _launcher_select "$name") || break
      else
        selected=$(printf '%s\n' \
          'show|Информация о модели' \
          'run|Запустить модель' \
          'remove|Удалить модель с диска' | _launcher_select "$name") || break
      fi
      action="${selected%%|*}"
      while true; do
        if [[ "$action" == remove ]]; then
          if _qm_ollama_remove_model "$name"; then
            _qm_after
            rc=$?
            (( rc == 12 || rc == 13 )) && return "$rc"
            # Refresh the installed-model list after deletion.
            break 2
          fi
          # A cancelled deletion keeps the user at this model's actions.
          break
        fi
        case "$action" in
          show) ollama show "$name" ;;
          run) ollama run "$name" ;;
          stop) ollama stop "$name" ;;
        esac
        _qm_after
        rc=$?
        case "$rc" in
          10) continue ;;  # repeat same action
          11) break ;;     # back to model action menu
          12|13) return "$rc" ;;
        esac
      done
    done
  done
}

# Homebrew package list: inspect a package without memorizing its name.
_qm_brew_browse() {
  local selected name output kind line
  local -a entries
  output=$(brew list --formula -1 2>&1) || { print -r -- "$output"; return 0; }
  entries=("all|Показать весь список установленных пакетов")
  while IFS= read -r line; do
    [[ -n "$line" ]] && entries+=("formula:$line|$line · formula")
  done <<< "$output"
  output=$(brew list --cask -1 2>&1) || { print -r -- "$output"; return 0; }
  while IFS= read -r line; do
    [[ -n "$line" ]] && entries+=("cask:$line|$line · cask")
  done <<< "$output"

  while true; do
    selected=$(printf '%s\n' "${entries[@]}" | _launcher_select 'Homebrew · пакеты') || return 10
    name="${selected%%|*}"
    if [[ "$name" == all ]]; then
      brew list
      return 0
    fi
    kind="${name%%:*}"
    name="${name#*:}"
    case "$kind" in
      formula) brew info --formula "$name" ;;
      cask) brew info --cask "$name" ;;
    esac
    _qm_after
    case $? in
      10|11) continue ;;
      12) return 12 ;;
      13) return 13 ;;
    esac
  done
}

# Git branches: branch name -> inspect recent history or summary.
_qm_git_branches_browse() {
  local selected branch action rc
  local -a entries
  [[ -n "$(git rev-parse --show-toplevel 2>/dev/null)" ]] || {
    print -r -- 'Текущая папка не является Git-репозиторием.'
    return 0
  }
  entries=('all|Показать все локальные ветки')
  while IFS= read -r branch; do
    [[ -n "$branch" ]] && entries+=("$branch|$branch")
  done < <(git for-each-ref --format='%(refname:short)' refs/heads)
  while true; do
    selected=$(printf '%s\n' "${entries[@]}" | _launcher_select 'Git · ветки') || return 10
    branch="${selected%%|*}"
    if [[ "$branch" == all ]]; then git branch; return 0; fi
    # Esc from branch actions returns to branch list.
    while true; do
      selected=$(printf '%s\n' \
        'log|Последние 10 коммитов' \
        'show|Последний коммит (подробно)' | _launcher_select "Git · $branch") || break
      action="${selected%%|*}"
      while true; do
        case "$action" in
          log) git log -10 --oneline --decorate "$branch" ;;
          show) git show --stat --oneline "$branch" ;;
        esac
        _qm_after
        rc=$?
        case "$rc" in
          10) continue ;;  # repeat command
          11) break ;;     # back to branch actions
          12|13) return "$rc" ;;
        esac
      done
    done
  done
}

_qm_git_diff_browse() {
  local selected file
  local -a entries
  entries=('all|Показать полный git diff')
  while IFS= read -r file; do
    [[ -n "$file" ]] && entries+=("file|$file")
  done < <(git diff --name-only)
  while true; do
    selected=$(printf '%s\n' "${entries[@]}" | _launcher_select 'Git · изменения') || return 10
    case "${selected%%|*}" in
      all) git diff; return 0 ;;
      file) git diff -- "${selected#*|}" ;;
    esac
    _qm_after
    case $? in
      10|11) continue ;;
      12) return 12 ;;
      13) return 13 ;;
    esac
  done
}

# pip list uses machine-readable freeze format, preserving package names.
_qm_python_packages_browse() {
  local selected line package output
  local -a entries
  output=$(python3 -m pip list --format=freeze 2>&1) || { print -r -- "$output"; return 0; }
  entries=('all|Показать все установленные пакеты')
  while IFS= read -r line; do
    [[ "$line" == *'=='* ]] || continue
    package="${line%%==*}"
    entries+=("$package|$line")
  done <<< "$output"
  while true; do
    selected=$(printf '%s\n' "${entries[@]}" | _launcher_select 'Python · пакеты') || return 10
    package="${selected%%|*}"
    if [[ "$package" == all ]]; then python3 -m pip list; return 0; fi
    python3 -m pip show "$package"
    _qm_after
    case $? in
      10|11) continue ;;
      12) return 12 ;;
      13) return 13 ;;
    esac
  done
}

_qm_adb_browse() {
  local output selected serial action line rc
  local -a entries
  output=$(adb devices -l 2>&1) || { print -r -- "$output"; return 0; }
  entries=('all|Показать список всех устройств')
  while IFS= read -r line; do
    [[ "$line" == *$'\t'* ]] || continue
    serial="${line%%[[:space:]]*}"
    [[ -n "$serial" ]] && entries+=("$serial|$line")
  done <<< "$output"
  while true; do
    selected=$(printf '%s\n' "${entries[@]}" | _launcher_select 'ADB · устройства') || return 10
    serial="${selected%%|*}"
    if [[ "$serial" == all ]]; then adb devices -l; return 0; fi
    # Esc from device actions returns to the device list.
    while true; do
      selected=$(printf '%s\n' \
        'info|Модель и версия Android' \
        'shell|Открыть shell устройства' | _launcher_select "ADB · $serial") || break
      action="${selected%%|*}"
      while true; do
        case "$action" in
          info)
            adb -s "$serial" shell getprop ro.product.model
            adb -s "$serial" shell getprop ro.build.version.release ;;
          shell) adb -s "$serial" shell ;;
        esac
        _qm_after
        rc=$?
        case "$rc" in
          10) continue ;;  # repeat command
          11) break ;;     # back to device actions
          12|13) return "$rc" ;;
        esac
      done
    done
  done
}

# ============================================================
# Hermes profiles
# ============================================================

# Profiles are retrieved only when entering Hermes (never at menu startup).
# Handles both the simple list and the tabular output of Hermes versions.
_qm_hermes_profiles() {
  local output
  if ! command -v hermes >/dev/null 2>&1; then
    print -r -- 'Команда hermes не найдена в PATH.' >&2
    return 1
  fi
  output=$(hermes profile list 2>&1) || {
    print -r -- "$output" >&2
    return 1
  }
  print -r -- "$output" | awk '
    {
      gsub(/\033\[[0-9;]*[[:alpha:]]/, "")
      line=$0
      sub(/^[[:space:]]*/, "", line)
      if (line ~ /^\*/) sub(/^\*[[:space:]]*/, "", line)
      split(line, fields, /[[:space:]]+/)
      name=fields[1]
      sub(/^[^[:alnum:]_]+/, "", name)
      if (name ~ /^[[:alnum:]_][[:alnum:]_-]*$/ && name ~ /[[:alnum:]]/ && name != "Profile" && name != "Distribution") {
        if (!seen[name]++) print name
      }
    }
  '
}

# Choose from actual profiles, then choose an operation. Esc backs out one level.
_qm_hermes_browse() {
  local output profile selected action rc
  local -a profiles entries
  if ! command -v hermes >/dev/null 2>&1; then
    print -r -- 'Hermes не найден. Проверь установку и PATH.'
    return 10
  fi
  while true; do
    output=$(_qm_hermes_profiles) || return 10
    profiles=()
    entries=()
    [[ -n "$output" ]] && profiles=("${(@f)output}")
    if (( ${#profiles} == 0 )); then
      print -r -- 'Профили Hermes не обнаружены.'
      hermes profile list
      return 10
    fi
    for profile in "${profiles[@]}"; do
      entries+=("$profile|$profile")
    done
    selected=$(printf '%s\n' "${entries[@]}" | _launcher_select 'Hermes · выбрать профиль') || return 10
    profile="${selected%%|*}"

    while true; do
      selected=$(printf '%s\n' \
        'chat|Запустить чат с этим профилем' \
        'show|Информация о профиле' \
        'use|Сделать профилем по умолчанию' | \
        _launcher_select "Hermes · $profile") || break
      action="${selected%%|*}"
      case "$action" in
        chat)
          hermes -p "$profile" chat ;;
        show)
          hermes profile show "$profile" ;;
        use)
          _launcher_prompt "Назначить профиль $profile профилем по умолчанию? [y/n]" yesno || continue
          if [[ "$REPLY" == yes ]]; then
            hermes profile use "$profile"
          else
            continue
          fi ;;
      esac
      _qm_after
      rc=$?
      case "$rc" in
        10) continue ;;   # repeat the chosen command
        11) continue ;;   # back to actions for this profile
        12|13) return "$rc" ;;
      esac
    done
  done
}

_qm_git_log_browse() {
  local selected sha line output
  local -a entries
  output=$(git log -10 --format='%h %s' 2>&1) || {
    print -r -- "$output"
    return 0
  }
  entries=('all|Показать последние 10 коммитов')
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    sha="${line%% *}"
    entries+=("$sha|$line")
  done <<< "$output"
  while true; do
    selected=$(printf '%s\n' "${entries[@]}" | _launcher_select 'Git · коммиты') || return 10
    sha="${selected%%|*}"
    if [[ "$sha" == all ]]; then
      git log -10 --oneline --decorate
      return 0
    fi
    git show --stat --oneline "$sha"
    _qm_after
    case $? in
      10|11) continue ;;
      12) return 12 ;;
      13) return 13 ;;
    esac
  done
}

# ============================================================
# Other tool submenus
# ============================================================

_qm_action_picker() {
  local category="$1" selected
  case "$category" in
    ollama)
      selected=$(printf '%s\n' \
        'list|Установленные модели · выбрать' 'ps|Загруженные модели · выбрать' \
        'run|Запустить модель' 'show|Информация о модели' \
        'stopone|Выгрузить выбранную модель' \
        'stopall|Выгрузить все модели' \
        'pull|Установить модель (ollama pull)' \
        'remove|Удалить установленную модель' \
        'version|Версия Ollama' |
        _launcher_select 'Ollama') || return 10 ;;
    codex)
      selected=$(printf '%s\n' 'start|Запустить Codex CLI' \
        'resume|Продолжить сессию Codex' | _launcher_select 'Codex') || return 10 ;;
    vpn)
      selected=$(printf '%s\n' 'udp|Подключиться через UDP' \
        'tcp|Подключиться через TCP' | _launcher_select 'Yandex VPN') || return 10 ;;
    homebrew)
      selected=$(printf '%s\n' 'list|Установленные пакеты · выбрать' \
        'update|Обновить индексы Homebrew' \
        'upgrade|Обновить пакеты' 'doctor|Диагностика Homebrew' |
        _launcher_select 'Homebrew') || return 10 ;;
    git)
      selected=$(printf '%s\n' 'status|Статус репозитория' \
        'log|Последние 10 коммитов · выбрать' 'branch|Локальные ветки · выбрать' \
        'branchlog|Просмотреть коммиты выбранной ветки' \
        'diff|Незакоммиченные изменения · выбрать файл' \
        'filediff|Diff выбранного изменённого файла' |
        _launcher_select 'Git') || return 10 ;;
    python)
      selected=$(printf '%s\n' 'version|Версия Python' \
        'repl|Интерактивный Python' 'venv|Создать .venv в текущей папке' \
        'packages|Установленные Python-пакеты · выбрать' |
        _launcher_select 'Python') || return 10 ;;
    sublime|vscode)
      selected=$(printf '%s\n' 'app|Открыть приложение' \
        'folder|Открыть текущую папку' | _launcher_select 'Editor') || return 10 ;;
    adb)
      selected=$(printf '%s\n' 'devices|Подключённые устройства · выбрать' \
        'shell|ADB shell — выбрать устройство' \
        'restart|Перезапустить ADB server' \
        'info|Информация об устройстве — выбрать устройство' |
        _launcher_select 'Android ADB') || return 10 ;;
    *) return 10 ;;
  esac
  REPLY="${selected%%|*}"
  return 0
}

_qm_execute_action() {
  local category="$1" action="$2" model serial
  print
  case "$category:$action" in
    ollama:list) _qm_ollama_browse installed ;;
    ollama:ps) _qm_ollama_browse loaded ;;
    ollama:version) ollama --version ;;
    ollama:pull) _qm_ollama_pull ;;
    ollama:remove)
      _launcher_ollama_pick installed 'Удалить установленную модель' || return 10
      model="$REPLY"
      _qm_ollama_remove_model "$model" || return 10 ;;
    ollama:stopone) _launcher_ollama_stop one ;;
    ollama:stopall) _launcher_ollama_stop all ;;
    ollama:run)
      _launcher_ollama_pick installed 'Запустить модель' || return 10
      model="$REPLY"
      ollama run "$model" ;;
    ollama:show)
      _launcher_ollama_pick installed 'Информация о модели' || return 10
      model="$REPLY"
      ollama show "$model" ;;
    codex:start) codex ;;
    codex:resume) codex resume ;;
    vpn:udp) _launcher_vpn_start udp ;;
    vpn:tcp) _launcher_vpn_start tcp ;;
    homebrew:list) _qm_brew_browse ;;
    homebrew:update) brew update ;;
    homebrew:doctor) brew doctor ;;
    homebrew:upgrade)
      _launcher_prompt 'Обновить установленные пакеты? [y/n]' yesno || return 10
      [[ "$REPLY" == yes ]] && brew upgrade ;;
    git:status) git status ;;
    git:log) _qm_git_log_browse ;;
    git:branch) _qm_git_branches_browse ;;
    git:branchlog) _qm_git_branch_pick || return 10 ;;
    git:diff) _qm_git_diff_browse ;;
    git:filediff) _qm_git_file_pick || return 10 ;;
    python:version) python3 --version ;;
    python:repl) python3 ;;
    python:packages) _qm_python_packages_browse ;;
    python:venv)
      if [[ -e .venv ]]; then
        print -r -- '.venv уже существует'
      else
        python3 -m venv .venv
      fi ;;
    sublime:app) open -a 'Sublime Text' ;;
    sublime:folder) open -a 'Sublime Text' "$PWD" ;;
    vscode:app) open -a 'Visual Studio Code' ;;
    vscode:folder) open -a 'Visual Studio Code' "$PWD" ;;
    adb:devices) _qm_adb_browse ;;
    adb:restart) adb kill-server && adb start-server ;;
    adb:shell)
      _qm_adb_pick || return 10
      serial="$REPLY"
      adb -s "$serial" shell ;;
    adb:info)
      _qm_adb_pick || return 10
      serial="$REPLY"
      adb -s "$serial" shell getprop ro.product.model
      adb -s "$serial" shell getprop ro.build.version.release ;;
  esac
  return $?
}

_launcher_action() {
  local category="$1" action rc
  while true; do
    _qm_action_picker "$category" || return 11
    action="$REPLY"
    while true; do
      _qm_execute_action "$category" "$action"
      rc=$?
      (( rc == 10 )) && break
      (( rc == 12 || rc == 13 )) && return "$rc"
      _qm_after
      rc=$?
      case "$rc" in
        10) continue ;;
        11) break ;;
        12|13) return "$rc" ;;
      esac
    done
  done
}

# ============================================================
# Main menu
# ============================================================

launcher() {
  local selected category git_info rc
  local -a menu_items
  if ! command -v fzf >/dev/null 2>&1; then
    print -r -- 'Не найден fzf. Установи: brew install fzf'
    return 1
  fi
  while true; do
    git_info=$(_launcher_git_status)
    menu_items=(
      'vpn|Yandex VPN|UDP / TCP'
      'ollama|Ollama|Управление моделями'
      'hermes|Hermes|AI-агенты / профили'
      'codex|Codex|CLI'
      'chatgpt|ChatGPT|Desktop'
      'network|Сетевые утилиты|Ping / DNS / HTTP / TCP'
      'devtools|Инструменты разработчика|UUID / JSON / Base64 / JWT'
      'homebrew|Homebrew|Пакеты / Обслуживание'
      "git|Git|$git_info"
      'python|Python|Окружение'
      'sublime|Sublime Text|Редактор'
      'vscode|VS Code|Редактор'
      'adb|Android ADB|Устройства'
      'exit|Терминал|Вернуться в shell'
    )
    selected=$(_launcher_format_items "${menu_items[@]}" | _launcher_select 'Quick Menu') || return 0
    category="${selected%%|*}"
    case "$category" in
      exit) return 0 ;;
      chatgpt)
        open -a 'ChatGPT'
        _qm_after
        rc=$?
        [[ "$rc" == 13 ]] && return 0
        continue ;;
      hermes) _qm_hermes_browse; rc=$? ;;
      network) _launcher_network; rc=$? ;;
      devtools) _launcher_devtools; rc=$? ;;
      *) _launcher_action "$category"; rc=$? ;;
    esac
    [[ "$rc" == 13 ]] && return 0
  done
}

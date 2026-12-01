# macOS: переключение раскладки по Caps Lock через F18

Инструкция для чистой установки macOS или переезда на новый Mac. Проверенная конфигурация: MacBook, Logitech MX Keys S (Bluetooth), Karabiner-Elements и OpenLogi.

## Зачем это нужно

Штатное переключение RU ↔ EN по Caps Lock иногда не срабатывает. Вместо него назначаем Caps Lock на F18, а F18 используем как системное сочетание для переключения источника ввода.

Для встроенной клавиатуры используем Karabiner-Elements. Для MX Keys S используем штатный `hidutil`: включение **Modify events** для Logitech в Karabiner приводило к отказу дополнительных клавиш над цифровым блоком, управляемых OpenLogi. Через HID++ 0x1B04 клавиатура не предоставляет Caps Lock для переназначения, поэтому правка bindings в OpenLogi не решает эту задачу.

Итоговая схема:

```text
MacBook Caps Lock  → Karabiner → F18 ┐
                                    ├→ macOS → RU ↔ EN
MX Keys S Caps Lock → hidutil → F18 ┘

IOKit → LaunchEvents → Swift-обработчик → LaunchAgent → hidutil
OpenLogi → дополнительные клавиши Logitech (независимо)
```

## 1. Настройка Karabiner-Elements

Установить [Karabiner-Elements](https://karabiner-elements.pqrs.org/), запустить и выдать запрашиваемые системные разрешения (включая разрешение виртуального HID-драйвера и мониторинг ввода, если требуется).

1. Открыть **Karabiner-Elements → Devices**.
2. Включить **Modify events** для встроенной клавиатуры MacBook.
3. Открыть **Simple Modifications** и выбрать встроенную клавиатуру, а не `For all devices`.
4. Нажать **Add item** и установить `caps_lock` → `f18` (Modifier keys → Function keys).
5. Для **MX Keys S** оставить **Modify events** выключенным. Если ранее было создано отдельное правило для Logitech, удалить его.
6. При необходимости проверить F18 в Karabiner-EventViewer.

## 2. Настройка переключения раскладки в macOS

1. Открыть **System Settings → Keyboard → Text Input → Edit** (Системные настройки → Клавиатура → Ввод текста → Изменить).
2. Добавить русскую и английскую раскладки, если они ещё не добавлены.
3. Отключить штатную опцию переключения на латинский источник ввода по Caps Lock, если она включена.
4. Открыть **Keyboard → Keyboard Shortcuts → Input Sources** (Сочетания клавиш → Источники ввода).
5. Включить **Select the previous input source** (Выбрать предыдущий источник ввода), дважды нажать на текущее сочетание и нажать Caps Lock на встроенной клавиатуре. Должна записаться F18.
6. Проверить, что Caps Lock переключает RU ↔ EN. Если F18 занята другим сочетанием, устранить конфликт.

Названия пунктов могут немного отличаться в зависимости от версии и языка macOS. При двух раскладках выбор предыдущего источника обеспечивает переключение между ними.

## 3. Настройка Logitech и проверка hidutil

Установить и настроить OpenLogi, подключить MX Keys S по Bluetooth. Убедиться, что дополнительные клавиши работают, а **Modify events** для MX Keys S в Karabiner выключен.

Проверить идентификаторы:

```bash
hidutil list | grep -i 'MX KEYS S'
```

Для проверенного подключения:

| Параметр | Hex | Decimal |
|---|---|---|
| VendorID | `0x046D` | `1133` |
| ProductID | `0xB378` | `45944` |

Класс сервиса: `AppleUserHIDEventService`, UsagePage: `1`, Usage: `6`. При подключении через Bolt или другую клавиатуру идентификаторы и класс могут отличаться: тогда их нужно заменить во всех соответствующих командах и plist ниже.

Проверить существующее переназначение (команда установки заменяет весь массив UserKeyMapping для выбранного устройства; если он не пуст, сначала сохранить и учесть прежние правила):

```bash
hidutil property --matching '{"VendorID":0x046D,"ProductID":0xB378}' --get UserKeyMapping
```

Применить правило:

```bash
hidutil property \
  --matching '{"VendorID":0x046D,"ProductID":0xB378}' \
  --set '{"UserKeyMapping":[{"HIDKeyboardModifierMappingSrc":0x700000039,"HIDKeyboardModifierMappingDst":0x70000006D}]}'
```

`0x700000039` — Caps Lock; `0x70000006D` — F18.

Проверить переключение раскладки на обеих клавиатурах и дополнительные клавиши Logitech. Если ручной запуск не работает, не переходить к автоматизации до устранения проблемы.

## 4. Автоматическое восстановление без периодического опроса

`hidutil` может терять настройки при переподключении устройства и перезагрузке. Используем два пользовательских LaunchAgent: первый применяет правило при входе, второй реагирует на появление HID-сервиса и запускает первый через `launchctl kickstart`.

Не используется `StartInterval`: в первоначальном варианте с интервалом 15 секунд наблюдалась задержка около 10 секунд после переподключения. Событийный вариант был проверен на MX Keys S и работал исправно.

Все команды рассчитаны на zsh/bash, выполняются от обычного пользователя без `sudo`. На новом Mac пути сформируются из текущего `$HOME`.

### 4.1. Подготовить Swift

```bash
xcode-select -p
swiftc --version
```

Если инструменты разработчика отсутствуют, выполнить `xcode-select --install`, завершить установку и повторить проверку.

```bash
mkdir -p ~/.local/bin ~/.local/src ~/Library/LaunchAgents

cat > ~/.local/src/mxkeys-trigger.swift <<'SWIFT'
import Foundation
import XPC
import Darwin

let job = "gui/\(getuid())/local.mxkeys.capslock"

xpc_set_event_stream_handler(
    "com.apple.iokit.matching",
    DispatchQueue.main
) { _ in
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        let process = Process()
        process.executableURL = URL(
            fileURLWithPath: "/bin/launchctl"
        )
        process.arguments = ["kickstart", "-k", job]

        do {
            try process.run()
            process.waitUntilExit()
            exit(process.terminationStatus)
        } catch {
            fputs("\(error)\n", stderr)
            exit(1)
        }
    }
}

dispatchMain()
SWIFT

swiftc -O ~/.local/src/mxkeys-trigger.swift \
  -o ~/.local/bin/mxkeys-trigger
```

Задержка в одну секунду позволяет HID-сервису инициализироваться. Обработчик получает XPC-событие, запускает агент переназначения и завершается. На новом Mac предпочтительно компилировать исходник заново.

### 4.2. Создать LaunchAgent переназначения

Если инструкция выполняется повторно поверх существующей установки, сначала выгрузить прежние агенты и сохранить копии их plist и исходника вне `~/Library/LaunchAgents` (см. раздел удаления; удалять файлы необязательно).

```bash
cat > ~/Library/LaunchAgents/local.mxkeys.capslock.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
"http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>local.mxkeys.capslock</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/hidutil</string>
        <string>property</string>
        <string>--matching</string>
        <string>{"VendorID":0x046D,"ProductID":0xB378}</string>
        <string>--set</string>
        <string>{"UserKeyMapping":[{"HIDKeyboardModifierMappingSrc":0x700000039,"HIDKeyboardModifierMappingDst":0x70000006D}]}</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
</dict>
</plist>
PLIST
```

### 4.3. Создать событийный LaunchAgent

Важно: здесь heredoc без кавычек, чтобы `$HOME` раскрылся в абсолютный путь текущего пользователя.

```bash
cat > ~/Library/LaunchAgents/local.mxkeys.trigger.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
"http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>local.mxkeys.trigger</string>
    <key>ProgramArguments</key>
    <array>
        <string>$HOME/.local/bin/mxkeys-trigger</string>
    </array>
    <key>LaunchEvents</key>
    <dict>
        <key>com.apple.iokit.matching</key>
        <dict>
            <key>local.mxkeys.connected</key>
            <dict>
                <key>IOProviderClass</key>
                <string>AppleUserHIDEventService</string>
                <key>VendorID</key>
                <integer>1133</integer>
                <key>ProductID</key>
                <integer>45944</integer>
                <key>IOMatchLaunchStream</key>
                <true/>
            </dict>
        </dict>
    </dict>
</dict>
</plist>
PLIST
```

### 4.4. Проверить и загрузить агенты

```bash
plutil -lint \
  ~/Library/LaunchAgents/local.mxkeys.capslock.plist \
  ~/Library/LaunchAgents/local.mxkeys.trigger.plist
```

Оба файла должны получить `OK`. Затем:

```bash
launchctl bootstrap gui/$(id -u) \
  ~/Library/LaunchAgents/local.mxkeys.capslock.plist

launchctl bootstrap gui/$(id -u) \
  ~/Library/LaunchAgents/local.mxkeys.trigger.plist
```

## 5. Проверка результата

```bash
launchctl list | grep local.mxkeys
ps -axo pid,etime,time,%cpu,command | grep '[m]xkeys-trigger'
```

После завершения обработки ожидается:

```text
-    0    local.mxkeys.capslock
-    0    local.mxkeys.trigger
```

`ps` не должен показывать работающий обработчик в состоянии покоя.

```bash
/usr/libexec/PlistBuddy -c 'Print :StartInterval' \
  ~/Library/LaunchAgents/local.mxkeys.capslock.plist
```

Ожидается `Print: Entry, ":StartInterval", Does Not Exist` — периодический запуск отсутствует.

Проверить следующие сценарии:

- [ ] Caps Lock на встроенной клавиатуре переключает RU ↔ EN.
- [ ] Caps Lock на MX Keys S переключает RU ↔ EN.
- [ ] Дополнительные клавиши над цифровым блоком и остальные функции OpenLogi работают.
- [ ] После выключения и включения MX Keys S переназначение восстанавливается без ожидания прежнего 15-секундного интервала.
- [ ] После сна Mac переключение работает.
- [ ] После перезагрузки и входа в учётную запись переключение работает.
- [ ] В состоянии покоя обработчик не запущен.

На исходном Mac проверены рабочее переназначение, событийный запуск и завершение обоих агентов с кодом 0; отдельный тест после перезагрузки не был явно задокументирован. На новой macOS все сценарии стоит проверить заново.

## 6. Диагностика

Проверить фактическое правило:

```bash
hidutil property --matching '{"VendorID":0x046D,"ProductID":0xB378}' --get UserKeyMapping
```

Посмотреть состояние обработчика:

```bash
launchctl print gui/$(id -u)/local.mxkeys.trigger
launchctl print gui/$(id -u)/local.mxkeys.capslock
```

У событийного агента после подключения ожидается `immediate reason = xpc event` и увеличение `runs` (в момент обработки процесс может быть запущен). После завершения ожидается код 0. Если событийный агент не запускается, сверить `IOProviderClass`, VendorID и ProductID с актуальным выводом `hidutil list`.

Ручной запуск агента:

```bash
launchctl kickstart -k gui/$(id -u)/local.mxkeys.capslock
```

Если ручная команда `hidutil` работает, а агент — нет, проверить его код завершения, системные журналы и разрешения на мониторинг ввода в macOS. Не выдавать лишних разрешений и не отключать системную защиту без необходимости.

Если после обновления macOS перестал работать событийный механизм, можно временно вернуться к ручному запуску команды из раздела 3. XPC/IOKit-механизм не гарантирован для всех будущих версий macOS.

## 7. Полное удаление настройки для Logitech

Выгрузить сначала обработчик, затем агент переназначения:

```bash
launchctl bootout gui/$(id -u)/local.mxkeys.trigger
launchctl bootout gui/$(id -u)/local.mxkeys.capslock
```

Если агент уже выгружен, соответствующая команда может вернуть ошибку отсутствия сервиса.

Удалить только созданные в этой инструкции файлы:

```bash
rm -f ~/Library/LaunchAgents/local.mxkeys.trigger.plist \
      ~/Library/LaunchAgents/local.mxkeys.capslock.plist \
      ~/.local/bin/mxkeys-trigger \
      ~/.local/src/mxkeys-trigger.swift
```

Сбросить правило при подключённой клавиатуре (если до установки были другие правила, восстановить их вместо очистки массива):

```bash
hidutil property --matching '{"VendorID":0x046D,"ProductID":0xB378}' \
  --set '{"UserKeyMapping":[]}'
```

Если нужно отказаться от F18 и на встроенной клавиатуре, отдельно удалить правило в Karabiner и восстановить прежнее сочетание источников ввода в macOS.

## 8. Что сохранить в репозитории

Достаточно этой инструкции: она содержит весь исходный код и команды создания файлов. Дополнительно можно хранить Swift-исходник и plist как отдельные файлы, но не требуется переносить скомпилированный бинарник. При переносе готового событийного plist обязательно исправить абсолютный путь к бинарнику под нового пользователя.

Файлы установленной конфигурации:

```text
~/.local/src/mxkeys-trigger.swift
~/.local/bin/mxkeys-trigger
~/Library/LaunchAgents/local.mxkeys.capslock.plist
~/Library/LaunchAgents/local.mxkeys.trigger.plist
```

Отдельно при общем переезде можно сохранить конфигурации Karabiner (`~/.config/karabiner/karabiner.json`) и OpenLogi (`~/.config/openlogi/config.toml`). Для публичного репозитория предварительно проверить наличие персональных данных и идентификаторов устройств в этих конфигурациях.

## Справочные материалы

- [Karabiner-Elements](https://karabiner-elements.pqrs.org/)
- [Apple Technical Note TN2450: Remapping Keys in macOS](https://developer.apple.com/library/archive/technotes/tn2450/_index.html)
- [OpenLogi](https://github.com/AprilNEA/OpenLogi)
- Локальная документация: `man hidutil`, `man launchctl`, `man launchd.plist`.

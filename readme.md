# session-sync

Бэкап и восстановление логинов **Safari + Cursor** на macOS (для Guest-аккаунтов, где `$HOME` стирается при логауте).

## Использование

```bash
./session-sync.sh backup  [DIR]   # по умолчанию DIR = ~/Downloads
./session-sync.sh restore [DIR]
```

Результат: `DIR/session-sync.tar.gz.enc`, зашифрованный паролем (AES-256-CBC, PBKDF2). **Пароль не теряй** — без него архив бесполезен.

## Важно

- Запускать **только из Terminal.app**, не из терминала Cursor — скрипт убивает Cursor при работе.
- Перед первым `backup` хотя бы раз запусти Safari, чтобы macOS создал sandbox-контейнер.

## Что копируется

- `~/Library/Safari`, `~/Library/Containers/com.apple.Safari/Data/Library`, `~/Library/Group Containers/group.com.apple.Safari.SandboxBroker`
- Safari preference plists из `~/Library/Preferences`
- `~/Library/Application Support/Cursor`
- (опционально) запись `Cursor Safe Storage` из Keychain


cd desktop
git clone http://github.com/maximkz2025/tomorrow_script.git
chmod +x ~guest/desktop/tomorrow_script/session-sync.sh
./session-sync.sh backup

Создай пароль
Приложение создаст архив в папке Downloads

Закинь session-sync.tar.gz.enc в Телеграм и скрипт session-sync.sh

logout с Мака

пришел в школу
выбрал любой мак

login as guest

login to telegram web

скачал скрипт и архив в папку Downloads
в обычном терминале 
cd downloads
chmod +x ~guest/downloads/tomorrow_script/session-sync.sh
./session-sync.sh restore

Введи пароль

Зайди в Сафари 
сверху в левом углу, выбери History
Reopen all windows from the last section

Вкладки должны открыться
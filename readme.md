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


## Использование подробно
Заходим в Safari, логинемся во всех сайтах, где чаще всего сидите.

Открываем терминал например Iterm
Пишем в Терминал:
cd desktop
git clone https://github.com/maximkz2025/tomorrow_script.git

cd tomorrow_script

./session-sync.sh backup

Здесь попросят создать пароль
Дальше скрипт создаст архив в папке Downloads

Закинь session-sync.tar.gz.enc и скрипт session-sync.sh  в Телеграм например в избранное

все готово

logout с Мака

пришел в школу
выбрал любой мак

login as guest

login to telegram web

скачал скрипт и архив в папку Downloads

Потом в обычном терминале например Iterm

cd downloads
chmod +x ~guest/downloads/tomorrow_script/session-sync.sh
./session-sync.sh restore

Введи пароль

Зайди в Сафари 
сверху в левом углу, выбери History
Reopen all windows from the last session

Вкладки должны открыться

# ElseWhere

Своё приложение для подмены геопозиции на iPhone без джейлбрейка и без компьютера
после настройки. Ставится через sideload с бесплатным Apple ID: никаких особых
entitlements (VPN, App Groups) ему не нужно.

## Как устроено

```
ElseWhere ──TCP──▶ 10.7.0.1:62078 ──(LocalDevVPN заворачивает обратно)──▶ lockdownd этого же iPhone
               └─ CoreDeviceProxy → RSD → DVT LocationSimulation
```

- Протокол реализует открытая библиотека [idevice](https://github.com/jkcoxson/idevice)
  (Rust, через C FFI).
- Туннель до самого себя даёт бесплатный **LocalDevVPN** из App Store, поэтому
  ElseWhere не нужен свой Network Extension.
- В первый раз ElseWhere монтирует Developer Disk Image (вложен в приложение, взят
  из Xcode). Apple подписывает его под конкретный iPhone, для этого нужен интернет.
- iOS держит подменённую точку, пока открыт канал симуляции. Поэтому ElseWhere
  остаётся в фоне через фоновую геолокацию (синяя «пилюля» в статус-баре) и раз
  в 20 секунд переотправляет точку, при обрыве переподключается сам.

## Установка

1. На iPhone: Настройки → Конфиденциальность и безопасность → **Режим
   разработчика** → вкл., перезагрузка.
2. Установи **LocalDevVPN** из App Store, включи его.
3. Поставь `ElseWhere.ipa` любым sideload-инструментом (Sideloadly, AltStore,
   SideStore, Feather…).
4. Открой ElseWhere → ⚙︎ → «Импортировать pairing file». Подойдёт обычный pairing
   file (`.plist` / `.mobiledevicepairing`), например созданный `idevice_pair`
   или jitterbugpair. Ещё его можно открыть через «Поделиться → ElseWhere» или
   положить в папку ElseWhere через Finder.
5. Тапни по карте или найди адрес → **«Сюда»**. «Идти» ведёт точку к цели с
   заданной скоростью. «Сброс» возвращает настоящую геопозицию.

Не выгружай ElseWhere из переключателя приложений: когда процесс умирает, iPhone
возвращает реальное местоположение.

## Сборка

Нужны Xcode, Homebrew, `rustup` и `xcodegen` (`brew install rustup xcodegen`).

```bash
./scripts/build-idevice.sh   # собрать idevice под iOS и скопировать DDI из Xcode
./scripts/build-ipa.sh       # собрать неподписанный ElseWhere.ipa
```

Обновить DDI под новую iOS: обнови Xcode и снова запусти `build-idevice.sh`.

## Если не работает

Подробная ошибка видна в ⚙︎ → «Журнал».

| Ошибка | Что делать |
|---|---|
| CoreDeviceProxy / TCP provider | LocalDevVPN не включён или pairing file от другого устройства |
| Сессия lockdownd / Pairing file | pairing file устарел: в iOS сбрасывали доверие. Создай новый |
| Монтирование образа | телефон должен быть разблокирован, нужен интернет, включён режим разработчика |
| Точка сбрасывается через время | проверь, что ElseWhere разрешена геолокация (нужна для работы в фоне) |

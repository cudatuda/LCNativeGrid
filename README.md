# LCNativeGrid — 0.1.0 (experimental source)

Отдельный host-only твик для LiveContainer 3.8+. Цель — сетка без постоянного опроса интерфейса и без окна/оверлея поверх LCSwitcher.

## Что реализовано

- Кнопка App grid (иконка из четырёх квадратов) в панели штатного списка приложений.
- Отдельный экран UIKit в стеке существующего UINavigationController; возврат стандартной кнопкой Back.
- 4/5 колонок, поиск, сортировка по имени, обновление списка.
- Чтение локальных и общих .app, оригинальные иконки через провайдер LiveContainer или PNG.
- Запуск через штатную URL-схему livecontainer-launch; экран сетки перед запуском убирается.
- Скрытые приложения, неоднозначные имена папок и пакеты без читаемого LCAppInfo.plist не отображаются. Блокировки обрабатывает LiveContainer.
- Не меняет IPA и метаданные приложений; не удаляет файлы. Сохраняет только выбор количества колонок в UserDefaults.

## Ограничения

Это альтернативный экран, а не патч SwiftUI body. Штатный список нужен для контекстных меню, выбора контейнера и управления приложениями; виртуальный встроенный SideStore не отображается. После возврата из запущенного приложения может быть открыт штатный список. В этой версии автоматического перехода в сетку нет.

Используются внутренние имена LCAppBannerViewController, LCUtils, LCSharedUtils; на иных сборках кнопка может не появиться. SwiftUI может перезаписать UIBarButtonItem. Не подтверждена работа с LCSwitcher, iOS 27 и конкретными версиями LiveContainer. Не использовать одновременно с LCGridLayout во время проверки.

## Сборка

На Mac с Xcode и iPhoneOS SDK:

```sh
bash build.sh
```

Результат: `dist/LCNativeGrid.dylib`. Файл имеет ad-hoc подпись; LiveContainer должен переподписать его своим сертификатом.

Если Mac отсутствует, скачайте ZIP-артефакт **LCNativeGrid** из успешного запуска [GitHub Actions](https://github.com/cudatuda/LCNativeGrid/actions). Workflow автоматически запускается при push в main; релизы не публикуются автоматически.

## Установка после сборки

1. Удалить/отключить LCGridLayout, оставить LCSwitcher.
2. Импортировать LCNativeGrid.dylib в корневой раздел Tweaks и переподписать.
3. Settings → пять нажатий по версии → Developer Settings → Load Tweaks to LiveContainer Itself.
4. Полностью закрыть и открыть LiveContainer. В Apps нажать кнопку с четырьмя квадратами.
5. Для отката удалить LCNativeGrid.dylib через Tweaks и перезапустить. Если хост не открывается, удалить только файл твика через доступный файловый менеджер; не удалять LiveContainer и его данные.

## Проверки на устройстве

- Появляется ли кнопка, сохраняются ли штатные кнопки, работает ли Back.
- Поиск, 4/5 колонок, альбомный режим, изменение списка после установки IPA.
- Локальное/общее приложение, Face ID для заблокированного приложения, скрытое приложение не отображается.
- Запуск обычного и multitask-приложения; возврат, открытие LCSwitcher, переключение между приложениями.
- Отсутствие повторной сетки после возврата и возможность отката.

## Статус проверки

Синтаксическая проверка arm64 выполнена с ограниченными декларациями API. Сборка с официальным iOS SDK выполняется в GitHub Actions. Работоспособность и совместимость с LCSwitcher необходимо проверить на устройстве.

## Ссылки на изученные исходники

- https://github.com/LiveContainer/LiveContainer/blob/main/LiveContainerSwiftUI/Views/AppList/LCAppListView.swift
- https://github.com/LiveContainer/LiveContainer/blob/main/LiveContainerSwiftUI/Views/AppList/LCAppBanner/LCAppBannerViewController.swift
- https://github.com/LiveContainer/LiveContainer/blob/main/LiveContainerSwiftUI/Models/LCAppInfo.m
- https://github.com/Kan9e/LCGridLayout
- https://github.com/oilycn/LCSwitcher

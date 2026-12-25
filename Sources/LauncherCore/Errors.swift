import Foundation

public enum MacGamerError: Error, LocalizedError, Equatable {
    case rosettaMissing
    case runtimeNotInstalled
    case bundledRuntimeMissing
    case runtimeHashMismatch(component: String)
    case runtimeDownloadFailed(String)
    case wineBinaryMissing
    case wineMacdrvMissing
    case bottleNotFound(String)
    case bottleBroken(String)
    case steamPathMissing
    case steamPathInvalid(String)
    case steamNeedsRestart
    case steamGameRunning
    case steamShutdownTimedOut
    case gptkNotCapable
    case gptkPayloadInvalid(String)
    case gptkNotImported
    case unsupportedBackend(GraphicsBackend)
    case gameNotFound(String)
    case invalidDesktopSize(String)
    case missingExecutable(String)
    case processFailed(String)
    case dependencyFailed(String)
    case manifestMissing
    case io(String)

    public var errorDescription: String? {
        switch self {
        case .rosettaMissing:
            return "Rosetta 2 не установлена. Установите: softwareupdate --install-rosetta --agree-to-license"
        case .runtimeNotInstalled:
            return "Среда запуска не установлена. Нажмите «Установить» в мастере или выполните: macgamer runtime install"
        case .bundledRuntimeMissing:
            return "Встроенный архив Wine не найден. Соберите приложение из репозитория с Git LFS"
        case .runtimeHashMismatch(let component):
            return "Хеш компонента \(component) не совпал с манифестом"
        case .runtimeDownloadFailed(let detail):
            return "Не удалось скачать рантайм: \(detail)"
        case .wineBinaryMissing:
            return "В установленном рантайме не найден wine64"
        case .wineMacdrvMissing:
            return "Wine не экспортирует macdrv_functions"
        case .bottleNotFound(let id):
            return "Бутылка не найдена: \(id)"
        case .bottleBroken(let id):
            return "Префикс бутылки повреждён: \(id)"
        case .steamPathMissing:
            return "Путь к Steam не указан. Выполните: macgamer steam use <path>"
        case .steamPathInvalid(let path):
            return "Неверный путь к Steam: \(path)"
        case .steamNeedsRestart:
            return "Steam открыт с другими настройками запуска. Закройте его или добавьте --restart-steam"
        case .steamGameRunning:
            return "Steam открыт с другими настройками запуска. Закройте запущенную игру и повторите"
        case .steamShutdownTimedOut:
            return "Steam не закрылся. Закройте его вручную и повторите"
        case .gptkNotCapable:
            return "Текущий Wine не помечен gptkCapable. Бэкенд d3dmetal недоступен"
        case .gptkPayloadInvalid(let detail):
            return "Некорректный GPTK payload: \(detail)"
        case .gptkNotImported:
            return "D3DMetal не импортирован. Укажите DMG через macgamer gptk import <dmg>"
        case .unsupportedBackend(let backend):
            return "Бэкенд недоступен: \(backend.rawValue)"
        case .gameNotFound(let app):
            return "Игра не найдена в библиотеке: \(app)"
        case .invalidDesktopSize(let spec):
            return "Некорректный размер виртуального стола: \(spec). Допустимо от 640 до 7680"
        case .missingExecutable(let path):
            return "Исполняемый файл не найден: \(path)"
        case .processFailed(let detail):
            return "Ошибка процесса: \(detail)"
        case .dependencyFailed(let detail):
            return "Не удалось установить зависимость: \(detail)"
        case .manifestMissing:
            return "Манифест runtime.json не найден"
        case .io(let detail):
            return detail
        }
    }
}

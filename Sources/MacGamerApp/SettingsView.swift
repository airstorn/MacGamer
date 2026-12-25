import LauncherCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            if let steam = model.steamBottle {
                Section("Игры") {
                    Picker(selection: Binding(
                        get: { model.defaultBackend },
                        set: { model.setBackend($0) }
                    )) {
                        ForEach(model.backendChoices(including: steam.backend).filter { $0 != .wined3d }, id: \.self) {
                            Text($0.title).tag($0)
                        }
                    } label: {
                        Text("Графика по умолчанию")
                        Text("Для игр, где не выбрана своя графика")
                    }
                }
                Section("Steam") {
                    LabeledContent {
                        Button("Изменить…") { model.chooseSteamFile() }
                            .disabled(model.isBusy)
                    } label: {
                        Text("Расположение")
                        Text(steam.steamExePath ?? "Не указано")
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .help(steam.steamExePath ?? "")
                    }
                }
            }
            Section("Компоненты") {
                ForEach(model.serviceStatuses.filter { $0.id != "silicon" }) { service in
                    LabeledContent {
                        Image(systemName: service.health.symbol)
                            .foregroundStyle(service.health.color)
                            .accessibilityLabel(service.health.label)
                    } label: {
                        Text(service.name)
                        Text(service.detail)
                    }
                }
            }
            if !model.errorText.isEmpty {
                Text(model.errorText)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private extension ServiceHealth {
    var symbol: String {
        switch self {
        case .ok: "checkmark.circle.fill"
        case .missing: "xmark.circle.fill"
        case .optionalMissing: "minus.circle"
        }
    }

    var color: Color {
        switch self {
        case .ok: .green
        case .missing: .red
        case .optionalMissing: .secondary
        }
    }

    var label: String {
        switch self {
        case .ok: "Готово"
        case .missing: "Не настроено"
        case .optionalMissing: "Необязательно"
        }
    }
}

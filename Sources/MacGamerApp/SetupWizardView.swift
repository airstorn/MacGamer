import LauncherCore
import SwiftUI

struct SetupWizardView: View {
    private static let steps: [(step: SetupStep, title: String)] = [
        (.rosetta, "Rosetta"),
        (.runtime, "Wine и графика"),
        (.steam, "Steam")
    ]

    @EnvironmentObject private var model: AppModel

    var body: some View {
        if model.setupStatus.step == .unsupportedChip {
            ContentUnavailableView(
                model.setupStatus.title,
                systemImage: "cpu",
                description: Text(model.setupStatus.detail)
            )
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Подготовим Mac к играм")
                            .font(.largeTitle.bold())
                        Text("Это нужно сделать один раз.")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 20) {
                        ForEach(Array(Self.steps.enumerated()), id: \.element.step) { index, item in
                            stepRow(number: index + 1, title: item.title)
                        }
                    }
                }
                .frame(maxWidth: 520, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(40)
            }
        }
    }

    private var currentNumber: Int {
        (Self.steps.firstIndex { $0.step == model.setupStatus.step } ?? 0) + 1
    }

    private func stepRow(number: Int, title: String) -> some View {
        let isCurrent = number == currentNumber
        let isDone = number < currentNumber
        return HStack(alignment: .top, spacing: 14) {
            Image(systemName: isDone ? "checkmark.circle.fill" : "\(number).circle\(isCurrent ? ".fill" : "")")
                .font(.title2)
                .foregroundStyle(isDone ? AnyShapeStyle(.green) : isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .accessibilityLabel(isDone ? "Готово" : "Шаг \(number)")
            VStack(alignment: .leading, spacing: 12) {
                Text(isCurrent ? model.setupStatus.title : title)
                    .font(isCurrent ? .title2.weight(.semibold) : .title3)
                    .foregroundStyle(isCurrent ? .primary : .secondary)
                if isCurrent {
                    Text(model.setupStatus.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if model.isBusy {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(model.progressText)
                        }
                    } else {
                        actions
                    }
                    if !model.message.isEmpty {
                        Text(model.message)
                            .foregroundStyle(.secondary)
                    }
                    if !model.errorText.isEmpty {
                        Label(model.errorText, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch model.setupStatus.step {
        case .rosetta:
            primary("Установить") { model.installRosetta() }
        case .runtime:
            primary("Установить") { model.installRuntime() }
        case .steam:
            HStack(spacing: 10) {
                if model.steamBottle?.steamExePath == nil {
                    primary("Выбрать SteamSetup.exe…") { model.chooseSteamFile() }
                    Link("Скачать с сайта Steam", destination: URL(string: "https://store.steampowered.com/about/")!)
                } else {
                    primary("Запустить установщик") { model.openSteam() }
                        .disabled(model.isLaunching)
                    Button("Выбрать другой файл…") { model.chooseSteamFile() }
                        .controlSize(.large)
                }
            }
        case .ready, .unsupportedChip:
            EmptyView()
        }
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
    }
}

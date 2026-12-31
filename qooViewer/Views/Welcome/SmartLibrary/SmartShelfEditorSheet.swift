import SwiftUI

/// 編集するスマートシェルフ(新しく作るか、既にあるものを直すか)。
struct SmartShelfEditorTarget: Identifiable {
    var shelf: SmartShelf
    let isNew: Bool
    var id: UUID { shelf.id }
}

/// スマートシェルフの条件のシート(StackNest の SmartShelfEditorSheet と同じ形 ―― Apple Mail のルールの形)。
///
/// 上から: 名前 /「次の条件の [すべて / いずれか] に合う」/ 条件の行([欄] [演算子] [値] [−])/ [+] / キャンセル・保存。
/// 欄を替えても値の種類が同じなら演算子と値を保ち、種類が変わったときだけ既定へ戻す(StackNest と同じ)。
/// 保存できるのは、名前が空でなく、使える条件が 1 つ以上あるとき(**空の「含む」は全部に当たる**ので数えない)。
///
/// シートの中身は macOS が不透明に描くので、すりガラス面の輪郭は要らない(.claude/rules/text-tooltips-surfaces.md)。
struct SmartShelfEditorSheet: View {
    let target: SmartShelfEditorTarget
    let onSave: (SmartShelf) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var match: SmartShelfConditions.Match = .all
    @State private var rules: [SmartShelfRule] = []

    private var canSave: Bool {
        name.nonBlank != nil && rules.contains(where: \.isUsable)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(target.isNew ? "New Smart Collection" : "Edit Smart Collection")
                .font(.headline)
            HStack {
                Text("Name:")
                TextField("", text: $name, prompt: Text("Smart Collection"))
                    .textFieldStyle(.roundedBorder)
            }
            HStack(spacing: 6) {
                Text("Show books that match")
                Picker("", selection: $match) {
                    Text("all").tag(SmartShelfConditions.Match.all)
                    Text("any").tag(SmartShelfConditions.Match.any)
                }
                .labelsHidden()
                .fixedSize()
                Text("of the following conditions:")
            }
            // 列の幅は中身に合わせる。固定の幅の枠に入れると、枠より狭いメニューが中央に浮き、部品の間隔が不揃いになった(2026-12-30)。
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach($rules) { $rule in
                    SmartRuleRow(rule: $rule, canRemove: rules.count > 1) {
                        rules.removeAll { $0.id == rule.id }
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
            Button("Add Condition", systemImage: "plus") {
                rules.append(SmartShelfRule(field: .genre))
            }
            SheetButtons(confirm: "Save", isDisabled: !canSave) {
                dismiss()
            } onConfirm: {
                var shelf = target.shelf
                shelf.name = name.trimmed
                shelf.conditions = SmartShelfConditions(match: match, rules: rules.filter(\.isUsable))
                onSave(shelf)
                dismiss()
            }
        }
        .padding(20)
        .frame(width: 620)
        .onAppear {
            name = target.shelf.name
            match = target.shelf.conditions.match
            rules = target.shelf.conditions.rules.isEmpty ? [SmartShelfRule(field: .genre)] : target.shelf.conditions.rules
        }
    }
}

/// 条件の 1 行。
private struct SmartRuleRow: View {
    @Binding var rule: SmartShelfRule
    let canRemove: Bool
    let onRemove: () -> Void

    var body: some View {
        GridRow {
            Picker("", selection: fieldBinding) {
                ForEach(SmartField.allCases, id: \.self) { field in
                    Text(LocalizedStringKey(field.titleKey)).tag(field)
                }
            }
            .labelsHidden()
            .fixedSize()
            Picker("", selection: $rule.op) {
                ForEach(rule.field.valueType.operators, id: \.self) { op in
                    Text(LocalizedStringKey(op.titleKey)).tag(op)
                }
            }
            .labelsHidden()
            .fixedSize()
            // 値の要らない演算子でも列を空けておく(中身が無いと、−が値の列へずれる)。
            HStack(spacing: 0) { valueEditor }
                .frame(maxWidth: .infinity, alignment: .leading)
            if canRemove {
                IconOnlyButton(systemImage: "minus.circle", help: "Remove This Condition", action: onRemove)
                    .buttonStyle(.borderless)
            }
        }
    }

    /// 欄を替えたとき、値の種類が変わるなら演算子と値を既定へ戻す。
    private var fieldBinding: Binding<SmartField> {
        Binding(get: { rule.field }, set: { field in
            let sameType = field.valueType == rule.field.valueType
            rule.field = field
            if !sameType || !field.valueType.operators.contains(rule.op) {
                rule.op = field.valueType.operators[0]
                rule.text = field.choices.first?.value ?? ""
                rule.number = field.valueType.defaultNumber
            } else if !field.choices.isEmpty, !field.choices.contains(where: { $0.value == rule.text }) {
                rule.text = field.choices.first?.value ?? ""
            }
        })
    }

    @ViewBuilder
    private var valueEditor: some View {
        switch rule.field.valueType {
        case .text:
            if !rule.op.takesNoValue {
                TextField("", text: $rule.text)
                    .textFieldStyle(.roundedBorder)
            }
        case .number:
            TextField("", value: $rule.number, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 80)
        case .days:
            HStack(spacing: 4) {
                TextField("", value: $rule.number, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 60)
                Text("days")
            }
        case .choice:
            Picker("", selection: $rule.text) {
                ForEach(rule.field.choices, id: \.value) { choice in
                    Text(LocalizedStringKey(choice.titleKey)).tag(choice.value)
                }
            }
            .labelsHidden()
            .fixedSize()
            .onAppear {
                if !rule.field.choices.contains(where: { $0.value == rule.text }) {
                    rule.text = rule.field.choices.first?.value ?? ""
                }
            }
        }
    }
}

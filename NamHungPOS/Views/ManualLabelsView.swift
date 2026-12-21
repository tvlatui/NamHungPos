import SwiftUI
import UIKit

private struct ManualEditTarget: Identifiable, Equatable {
    let id = UUID()
    var rowId: UUID
    var side: String // "left" | "right"
}

/// Cloned 1:1 from public/manual-labels.js — Displays ALL label rows in a smooth scrollable list;
/// tapping any label opens a floating editor sheet so the scroll position NEVER jumps!
struct ManualLabelsView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var rows: [ManualLabelRow] = []
    @State private var editingTarget: ManualEditTarget? = nil
    @State private var showBulkImport = false
    @State private var bulkText = ""
    @State private var bulkDuplicatePair = false
    @State private var showPrintPreviewConfirm = false
    @State private var isPrinting = false

    private let storageKey = "nh_ios_manual_labels_v1"

    private var totalPages: Int {
        rows.reduce(0) { $0 + max(1, $1.copies) }
    }

    var body: some View {
        let t = theme.themeId
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        Text("Chạm trực tiếp vào bất kỳ tem Trái / Phải nào để mở bảng chỉnh sửa nổi")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(t.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        ForEach(Array(rows.enumerated()), id: \.element.id) { idx, row in
                            rowPreviewCard(index: idx, row: row, t: t)
                        }

                        Button {
                            addNewBlankRow()
                        } label: {
                            Label("Thêm hàng tem mới", systemImage: "plus.circle.fill")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, fullWidth: true))
                        .padding(.top, 4)
                    }
                    .padding(14)
                }

                // Bottom Bar: ONLY the single "In" button (opens Preview -> Confirm / Cancel!)
                VStack(spacing: 8) {
                    Divider().overlay(t.line)
                    Button {
                        showPrintPreviewConfirm = true
                    } label: {
                        Label("In (\(totalPages) trang · 74×22mm)", systemImage: "printer.fill")
                    }
                    .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                    .disabled(rows.isEmpty)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                .background(t.surface)
            }
            .background(t.bg)
            .navigationTitle("In nhãn thủ công (\(rows.count) hàng)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            addNewBlankRow()
                        } label: {
                            Image(systemName: "plus")
                                .fontWeight(.bold)
                        }
                        .accessibilityLabel("Thêm hàng tem")

                        Button {
                            showBulkImport = true
                        } label: {
                            Image(systemName: "text.alignleft")
                        }
                        .accessibilityLabel("Nhập nhanh nhiều nhãn")
                    }
                }
            }
            .onAppear {
                if rows.isEmpty { loadDraft() }
            }
            .sheet(item: $editingTarget) { target in
                if let rIdx = rows.firstIndex(where: { $0.id == target.rowId }) {
                    ManualLabelFloatingEditorSheet(
                        rowIndex: rIdx,
                        row: $rows[rIdx],
                        initialSide: target.side,
                        onChanged: { persist() }
                    )
                    .presentationDetents([.fraction(0.68), .large])
                    .presentationDragIndicator(.visible)
                }
            }
            .sheet(isPresented: $showBulkImport) {
                bulkImportSheet(t: t)
            }
            .sheet(isPresented: $showPrintPreviewConfirm) {
                printPreviewConfirmSheet(t: t)
            }
        }
    }

    // MARK: - Full Visual Row Card (All Rows Visible & Scrollable!)

    private func rowPreviewCard(index idx: Int, row: ManualLabelRow, t: NHThemeId) -> some View {
        let previewImg = LabelPrintEngine.renderManualRowImage(row: row, scale: 2.0)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Hàng #\(idx + 1)")
                    .font(.caption.weight(.heavy))
                    .foregroundColor(t.accent)

                Spacer()

                // Compact copies stepper
                HStack(spacing: 4) {
                    Button {
                        if idx < rows.count {
                            rows[idx].copies = max(1, rows[idx].copies - 1)
                            persist()
                            Haptics.light()
                        }
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.subheadline)
                            .foregroundColor(t.muted)
                    }
                    .buttonStyle(.plain)

                    Text("×\(row.copies)")
                        .font(.caption.weight(.bold))
                        .foregroundColor(t.ink)
                        .frame(minWidth: 26)
                        .monospacedDigit()

                    Button {
                        if idx < rows.count {
                            rows[idx].copies = min(99, rows[idx].copies + 1)
                            persist()
                            Haptics.light()
                        }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.subheadline)
                            .foregroundColor(t.accent)
                    }
                    .buttonStyle(.plain)
                }

                // Copy Row button (duplicates into a new row right below)
                Button {
                    duplicateRow(at: idx)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .frame(width: 28, height: 26)
                        .background(t.secondaryFill)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Sao chép hàng #\(idx + 1)")

                // Delete Row button (theme danger color)
                if rows.count > 1 {
                    Button {
                        deleteRow(at: idx)
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                            .frame(width: 28, height: 26)
                            .background(t.danger)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Xóa hàng #\(idx + 1)")
                }
            }

            // Interactive 203 DPI Preview: tap left half or right half -> Floating Editor Sheet pops up!
            ZStack {
                Image(uiImage: previewImg)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(592.0 / 176.0, contentMode: .fit)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                HStack(spacing: 4) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            Haptics.light()
                            editingTarget = ManualEditTarget(rowId: row.id, side: "left")
                        }
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            Haptics.light()
                            editingTarget = ManualEditTarget(rowId: row.id, side: "right")
                        }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(t.ink.opacity(0.20), lineWidth: 1.2))
        }
        .padding(11)
        .background(t.surface)
        .clipShape(RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(t.line, lineWidth: 1))
    }

    // MARK: - Print Preview Confirmation Sheet (Opens on "In" -> Confirm or Cancel!)

    private func printPreviewConfirmSheet(t: NHThemeId) -> some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { idx, row in
                            let img = LabelPrintEngine.renderManualRowImage(row: row, scale: 2.0)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Hàng #\(idx + 1) · In \(row.copies) trang (74×22mm)")
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(t.accent)
                                    Spacer()
                                }
                                Image(uiImage: img)
                                    .resizable()
                                    .aspectRatio(592.0 / 176.0, contentMode: .fit)
                                    .background(Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(t.ink.opacity(0.22), lineWidth: 1.2))
                            }
                        }
                    }
                    .padding(14)
                }

                VStack(spacing: 8) {
                    Divider().overlay(t.line)
                    Text("Máy in LAN: \(store.settings.label_printer_host ?? "192.168.1.5"):\(store.settings.label_printer_port ?? 9100) · Tổng \(totalPages) trang")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(t.muted)

                    HStack(spacing: 10) {
                        Button("Hủy bỏ") {
                            showPrintPreviewConfirm = false
                        }
                        .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, fullWidth: true))
                        .disabled(isPrinting)

                        Button {
                            Task { await printAllManualLAN() }
                        } label: {
                            if isPrinting {
                                HStack(spacing: 6) {
                                    ProgressView().tint(.white)
                                    Text("Đang in...")
                                }
                            } else {
                                Label("Xác nhận In (\(totalPages) trang)", systemImage: "printer.fill")
                            }
                        }
                        .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                        .disabled(isPrinting)
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                }
                .background(t.surface)
            }
            .background(t.bg)
            .navigationTitle("Xem trước trước khi in")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - Bulk Import Sheet

    private func bulkImportSheet(t: NHThemeId) -> some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("Dán danh sách nhãn (mỗi dòng 1 tem):")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(t.ink)

                TextEditor(text: $bulkText)
                    .frame(minHeight: 160)
                    .padding(8)
                    .background(t.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(t.line, lineWidth: 1))

                Toggle("Nhân đôi mỗi dòng cho cả 2 tem Trái & Phải", isOn: $bulkDuplicatePair)
                    .font(.subheadline)

                Spacer()

                Button {
                    applyBulkImport()
                    showBulkImport = false
                } label: {
                    Label("Tạo danh sách tem", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(NHActionButtonStyle(role: .primary, theme: t, fullWidth: true))
                .disabled(bulkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(16)
            .background(t.bg)
            .navigationTitle("Nhập nhanh nhiều nhãn")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Hủy") { showBulkImport = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Row Operations & Persistence

    private func addNewBlankRow() {
        let newRow = ManualLabelRow(left: ManualLabelCell(text: ""), right: ManualLabelCell(text: ""), copies: 1)
        rows.append(newRow)
        persist()
        Haptics.light()
        editingTarget = ManualEditTarget(rowId: newRow.id, side: "left")
    }

    private func deleteRow(at idx: Int) {
        guard rows.count > 1, idx >= 0, idx < rows.count else { return }
        rows.remove(at: idx)
        persist()
        Haptics.light()
    }

    private func duplicateRow(at idx: Int) {
        guard idx >= 0 && idx < rows.count else { return }
        let src = rows[idx]
        let copyRow = ManualLabelRow(id: UUID(), left: src.left, right: src.right, copies: src.copies)
        rows.insert(copyRow, at: idx + 1)
        persist()
        Haptics.light()
        store.showToast("Đã sao chép sang Hàng #\(idx + 2)")
    }

    private func applyBulkImport() {
        let lines = bulkText
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return }

        var newRows: [ManualLabelRow] = []
        if bulkDuplicatePair {
            for ln in lines {
                var c = ManualLabelCell(text: ln)
                c.normalizeScales()
                newRows.append(ManualLabelRow(left: c, right: c, copies: 1))
            }
        } else {
            var i = 0
            while i < lines.count {
                var l = ManualLabelCell(text: lines[i]); l.normalizeScales()
                var r = ManualLabelCell(text: (i + 1 < lines.count) ? lines[i + 1] : ""); r.normalizeScales()
                newRows.append(ManualLabelRow(left: l, right: r, copies: 1))
                i += 2
            }
        }
        rows = newRows
        persist()
    }

    private func printAllManualLAN() async {
        isPrinting = true
        defer { isPrinting = false }
        var encoded: [String] = []
        for row in rows {
            let b64 = LabelPrintEngine.renderManualRowTSPLBase64(row: row)
            for _ in 0..<max(1, row.copies) {
                encoded.append(b64)
            }
        }
        do {
            _ = try await store.printLabelsTSPL(rowsBase64: encoded)
            showPrintPreviewConfirm = false
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(rows) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    private func loadDraft() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode([ManualLabelRow].self, from: data),
           !saved.isEmpty {
            rows = saved
        } else {
            var l = ManualLabelCell(text: "KỆ A1"); l.normalizeScales()
            var r = ManualLabelCell(text: "KỆ A2"); r.normalizeScales()
            rows = [ManualLabelRow(left: l, right: r, copies: 1)]
        }
    }
}

// MARK: - Floating Label Cell Editor Sheet (Never disrupts main scroll position!)

private struct ManualLabelFloatingEditorSheet: View {
    let rowIndex: Int
    @Binding var row: ManualLabelRow
    let initialSide: String
    let onChanged: () -> Void

    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.dismiss) private var dismiss

    @State private var side: String
    @State private var selectedCharIndices: Set<Int> = []
    @FocusState private var editorFocused: Bool

    init(rowIndex: Int, row: Binding<ManualLabelRow>, initialSide: String, onChanged: @escaping () -> Void) {
        self.rowIndex = rowIndex
        self._row = row
        self.initialSide = initialSide
        self.onChanged = onChanged
        _side = State(initialValue: initialSide)
    }

    private var cellBinding: Binding<ManualLabelCell> {
        Binding(
            get: { side == "left" ? row.left : row.right },
            set: { newVal in
                if side == "left" { row.left = newVal }
                else { row.right = newVal }
                onChanged()
            }
        )
    }

    var body: some View {
        let t = theme.themeId
        let cell = cellBinding.wrappedValue
        let textBinding = Binding<String>(
            get: { cellBinding.wrappedValue.text },
            set: { newText in
                var updated = cellBinding.wrappedValue
                updated.syncScales(from: updated.text, to: newText)
                cellBinding.wrappedValue = updated
                selectedCharIndices = selectedCharIndices.filter { $0 < newText.count }
            }
        )
        let previewImg = LabelPrintEngine.renderManualRowImage(row: row, scale: 2.0)

        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    // Live 203 DPI Preview right inside the floating editor (tap to switch Left/Right!)
                    ZStack {
                        Image(uiImage: previewImg)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(592.0 / 176.0, contentMode: .fit)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 8))

                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(side == "left" ? t.accent : Color.clear, lineWidth: 2.5)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    side = "left"
                                    selectedCharIndices.removeAll()
                                    Haptics.light()
                                }
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(side == "right" ? t.accent : Color.clear, lineWidth: 2.5)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    side = "right"
                                    selectedCharIndices.removeAll()
                                    Haptics.light()
                                }
                        }
                        .padding(3)
                    }
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(t.line, lineWidth: 1.2))

                    // Clean Text Input Card
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Nội dung \(side == "left" ? "Tem Trái" : "Tem Phải") (Enter để xuống dòng)")
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.muted)
                            Spacer()
                            if !cell.text.isEmpty {
                                Button("Xóa chữ") {
                                    textBinding.wrappedValue = ""
                                }
                                .font(.caption.weight(.bold))
                                .foregroundColor(t.danger)
                            }
                        }
                        TextEditor(text: textBinding)
                            .focused($editorFocused)
                            .font(.body.weight(.semibold))
                            .frame(minHeight: 76, maxHeight: 110)
                            .padding(8)
                            .background(t.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(t.accent.opacity(0.4), lineWidth: 1.2))
                    }

                    // Formatting Toggles Row
                    HStack(spacing: 6) {
                        fmtBtn("Đậm", active: cell.bold, t: t) {
                            var c = cell; c.bold.toggle(); cellBinding.wrappedValue = c
                        }
                        fmtBtn("IN HOA", active: cell.uppercase, t: t) {
                            var c = cell; c.uppercase.toggle(); cellBinding.wrappedValue = c
                        }
                        fmtBtn("Viền", active: cell.border, t: t) {
                            var c = cell; c.border.toggle(); cellBinding.wrappedValue = c
                        }
                        fmtBtn("Nền đen", active: cell.invert, t: t) {
                            var c = cell; c.invert.toggle(); cellBinding.wrappedValue = c
                        }
                    }

                    // Alignment Row + Mirror Left -> Right
                    HStack(spacing: 6) {
                        ForEach([("left", "text.alignleft"), ("center", "text.aligncenter"), ("right", "text.alignright")], id: \.0) { code, icon in
                            Button {
                                var c = cell; c.align = code; cellBinding.wrappedValue = c
                            } label: {
                                Image(systemName: icon)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(NHActionButtonStyle(role: cell.align == code ? .secondary : .outline, theme: t, compact: true))
                        }

                        Button {
                            if side == "left" {
                                row.right = row.left
                            } else {
                                row.left = row.right
                            }
                            onChanged()
                            Haptics.light()
                        } label: {
                            Label(side == "left" ? "Chép → Phải" : "Chép → Trái", systemImage: "arrow.left.arrow.right")
                        }
                        .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true))
                    }

                    // Per-Character Size Tweaker
                    let chars = Array(cell.text)
                    if !chars.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Phóng to / thu nhỏ từng ký tự:")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(t.muted)
                                Spacer()
                                Button("A−") { adjustScale(-0.15) }
                                    .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true))
                                    .disabled(selectedCharIndices.isEmpty)
                                Button("A+") { adjustScale(0.15) }
                                    .buttonStyle(NHActionButtonStyle(role: .secondary, theme: t, compact: true))
                                    .disabled(selectedCharIndices.isEmpty)
                                Button("1×") { resetScales() }
                                    .buttonStyle(NHActionButtonStyle(role: .outline, theme: t, compact: true))
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 5) {
                                    ForEach(Array(chars.enumerated()), id: \.offset) { idx, ch in
                                        if ch == "\n" {
                                            Text("↵")
                                                .font(.caption.weight(.bold))
                                                .foregroundColor(t.muted)
                                                .padding(.horizontal, 4)
                                        } else {
                                            let isSel = selectedCharIndices.contains(idx)
                                            let sc = idx < cell.charScales.count ? cell.charScales[idx] : 1.0
                                            Button {
                                                if isSel { selectedCharIndices.remove(idx) }
                                                else { selectedCharIndices.insert(idx) }
                                                Haptics.light()
                                            } label: {
                                                VStack(spacing: 1) {
                                                    Text(String(ch == " " ? "␣" : ch))
                                                        .font(.caption.weight(.bold))
                                                    Text(String(format: "%.1f", sc))
                                                        .font(.system(size: 8.5, weight: .semibold))
                                                }
                                                .foregroundColor(isSel ? .white : t.ink)
                                                .frame(minWidth: 28, minHeight: 36)
                                                .background(isSel ? t.accent : t.surface)
                                                .clipShape(RoundedRectangle(cornerRadius: 7))
                                                .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.line, lineWidth: 1))
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(14)
            }
            .background(t.bg)
            .navigationTitle("Sửa Hàng #\(rowIndex + 1) · \(side == "left" ? "Tem Trái" : "Tem Phải")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Xong") { dismiss() }
                        .fontWeight(.bold)
                }
            }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    editorFocused = true
                }
            }
        }
    }

    private func fmtBtn(_ title: String, active: Bool, t: NHThemeId, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(NHActionButtonStyle(role: active ? .secondary : .outline, theme: t, compact: true, fullWidth: true))
    }

    private func adjustScale(_ delta: Double) {
        var c = cellBinding.wrappedValue
        c.normalizeScales()
        for idx in selectedCharIndices where idx >= 0 && idx < c.charScales.count {
            c.charScales[idx] = min(3.5, max(0.4, c.charScales[idx] + delta))
        }
        cellBinding.wrappedValue = c
        Haptics.light()
    }

    private func resetScales() {
        var c = cellBinding.wrappedValue
        c.charScales = Array(repeating: 1.0, count: c.text.count)
        cellBinding.wrappedValue = c
        selectedCharIndices.removeAll()
        Haptics.light()
    }
}

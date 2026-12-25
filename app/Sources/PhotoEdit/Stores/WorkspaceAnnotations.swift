import Foundation

/// 文字批注这几步：选中、改字、结束输入、删除。
///
/// 都放在 store 里，是因为右侧面板和画面上的手势都要改同一个状态；
/// 以前「是不是在输入」只存在画面视图里，面板上的按钮改不动它，
/// 于是面板以为在选中、画面以为在输入，点来点去就多出空框。
extension WorkspaceStore {
    func recordAnnotationChange(_ label: String, before: [AIAnnotation]) {
        guard before != aiAnnotations else { return }
        var change = WorkspaceChange(label: label, before: [:], after: [:])
        change.selectionPhotoID = currentID
        change.annotationsBefore = before
        change.annotationsAfter = aiAnnotations
        undoChanges.append(change)
        if undoChanges.count > 100 { undoChanges.removeFirst() }
        redoChanges.removeAll()
    }

    func changeAnnotationColor(_ color: String) {
        annotationColor = color
        guard let index = activeAnnotationIndex, aiAnnotations.indices.contains(index) else { return }
        let before = aiAnnotations
        aiAnnotations[index].color = color
        if editingAnnotationIndex == nil { recordAnnotationChange("修改批注颜色", before: before) }
    }
    /// 新建一条文字批注：只有明说要加的时候才调用（画面双击、右侧「添加文字」）。
    @discardableResult
    func addAnnotationText(at point: [Double]? = nil) -> Int {
        finishAnnotationText()
        annotationEditBefore = aiAnnotations
        let spot = point ?? defaultAnnotationPoint()
        aiAnnotations.append(AIAnnotation(kind: "text", points: [spot], color: annotationColor))
        let index = aiAnnotations.count - 1
        activeAnnotationIndex = index
        editingAnnotationIndex = index
        return index
    }

    /// 面板上加文字时的落点：从上往下错开，不叠在一起。
    private func defaultAnnotationPoint() -> [Double] {
        let count = aiAnnotations.filter { $0.kind == "text" }.count
        return [0.5, min(0.86, 0.18 + 0.12 * Double(count))]
    }

    /// 点中一条批注（文字 / 箭头 / 涂画）：只选中，不新建。选中后可改颜色、拖动或按 Delete 删除。
    func selectAnnotationText(_ index: Int?) {
        if editingAnnotationIndex != index { finishAnnotationText() }
        guard let index, aiAnnotations.indices.contains(index) else { activeAnnotationIndex = nil; return }
        activeAnnotationIndex = index
        selectedMarkIndex = nil
        annotationColor = aiAnnotations[index].color
    }

    /// 进输入框改字。
    func beginEditingAnnotationText(_ index: Int) {
        if editingAnnotationIndex != index { finishAnnotationText() }
        guard aiAnnotations.indices.contains(index) else { return }
        if editingAnnotationIndex != index { annotationEditBefore = aiAnnotations }
        activeAnnotationIndex = index
        annotationColor = aiAnnotations[index].color
        editingAnnotationIndex = index
    }

    /// 输入结束（回车／Esc／点到别处）：空文字不留空框；有内容就留着选中，
    /// 接着还能改颜色、拖动、再点一下改字——写完那一下不该把东西收走。
    func finishAnnotationText() {
        guard let index = editingAnnotationIndex else { return }
        editingAnnotationIndex = nil
        let before = annotationEditBefore
        annotationEditBefore = nil
        if aiAnnotations.indices.contains(index), AnnotationTextRules.shouldDropAfterEditing(aiAnnotations[index].text) {
            aiAnnotations.remove(at: index)
            if let active = activeAnnotationIndex {
                activeAnnotationIndex = active == index ? nil : (active > index ? active - 1 : active)
            }
        }
        if let before { recordAnnotationChange("编辑文字", before: before) }
    }

    /// 删掉选中的那条批注（文字、箭头或涂画均可单独删除）。
    func deleteActiveAnnotationText() {
        finishAnnotationText()
        guard let index = activeAnnotationIndex, aiAnnotations.indices.contains(index) else { return }
        let before = aiAnnotations
        let label = aiAnnotations[index].kind == "text" ? "删除文字" : "删除批注"
        aiAnnotations.remove(at: index)
        editingAnnotationIndex = nil
        activeAnnotationIndex = nil
        recordAnnotationChange(label, before: before)
        status = "已删除所选批注 · ⌘Z 可撤销"
    }

    /// 按索引删除指定批注（用于画布上悬浮 × 删除按钮）。
    func deleteAnnotation(at index: Int) {
        finishAnnotationText()
        guard aiAnnotations.indices.contains(index) else { return }
        let before = aiAnnotations
        let label = aiAnnotations[index].kind == "text" ? "删除文字" : "删除批注"
        aiAnnotations.remove(at: index)
        if activeAnnotationIndex == index { activeAnnotationIndex = nil }
        else if let active = activeAnnotationIndex, active > index { activeAnnotationIndex = active - 1 }
        editingAnnotationIndex = nil
        recordAnnotationChange(label, before: before)
        status = "已删除批注 · ⌘Z 可撤销"
    }

    /// 撤销最后一条批注（上一轮去掉后索引可能越界，这里顺带兜住）。
    func undoLastAnnotation() {
        finishAnnotationText()
        guard undoChanges.last?.annotationsBefore != nil else { return }
        undo()
    }

    /// 只清批注，不动画好的选区。
    func clearAnnotations() {
        finishAnnotationText()
        let before = aiAnnotations
        aiAnnotations.removeAll()
        annotationDraft = []
        activeAnnotationIndex = nil
        editingAnnotationIndex = nil
        recordAnnotationChange("清除批注", before: before)
    }
}

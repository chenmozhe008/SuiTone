import Foundation

/// 文字批注这几步：选中、改字、结束输入、删除。
///
/// 都放在 store 里，是因为右侧面板和画面上的手势都要改同一个状态；
/// 以前「是不是在输入」只存在画面视图里，面板上的按钮改不动它，
/// 于是面板以为在选中、画面以为在输入，点来点去就多出空框。
extension WorkspaceStore {
    /// 新建一条文字批注：只有明说要加的时候才调用（画面双击、右侧「添加文字」）。
    @discardableResult
    func addAnnotationText(at point: [Double]? = nil) -> Int {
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

    /// 点中一条文字：只选中，不改字、不新建。选中后能拖、能改颜色。
    func selectAnnotationText(_ index: Int?) {
        if editingAnnotationIndex != index { finishAnnotationText() }
        guard let index, aiAnnotations.indices.contains(index) else { activeAnnotationIndex = nil; return }
        activeAnnotationIndex = index
        annotationColor = aiAnnotations[index].color
    }

    /// 进输入框改字。
    func beginEditingAnnotationText(_ index: Int) {
        if editingAnnotationIndex != index { finishAnnotationText() }
        guard aiAnnotations.indices.contains(index) else { return }
        activeAnnotationIndex = index
        annotationColor = aiAnnotations[index].color
        editingAnnotationIndex = index
    }

    /// 输入结束（回车／Esc／点到别处）：空文字不留空框；有内容就留着选中，
    /// 接着还能改颜色、拖动、再点一下改字——写完那一下不该把东西收走。
    func finishAnnotationText() {
        guard let index = editingAnnotationIndex else { return }
        editingAnnotationIndex = nil
        guard aiAnnotations.indices.contains(index) else { activeAnnotationIndex = nil; return }
        guard AnnotationTextRules.shouldDropAfterEditing(aiAnnotations[index].text) else { return }
        aiAnnotations.remove(at: index)
        if let active = activeAnnotationIndex {
            activeAnnotationIndex = active == index ? nil : (active > index ? active - 1 : active)
        }
    }

    /// 删掉选中的那条文字。
    func deleteActiveAnnotationText() {
        guard let index = activeAnnotationIndex, aiAnnotations.indices.contains(index) else { return }
        aiAnnotations.remove(at: index)
        editingAnnotationIndex = nil
        activeAnnotationIndex = nil
    }

    /// 撤销最后一条批注（上一轮去掉后索引可能越界，这里顺带兜住）。
    func undoLastAnnotation() {
        guard !aiAnnotations.isEmpty else { return }
        aiAnnotations.removeLast()
        editingAnnotationIndex = nil
        if let active = activeAnnotationIndex, active >= aiAnnotations.count { activeAnnotationIndex = nil }
    }

    /// 只清批注，不动画好的选区。
    func clearAnnotations() {
        aiAnnotations.removeAll()
        annotationDraft = []
        activeAnnotationIndex = nil
        editingAnnotationIndex = nil
    }
}

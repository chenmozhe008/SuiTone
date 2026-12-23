import AppKit
import SwiftUI

struct PhotoCanvas: View {
    @Bindable var store: WorkspaceStore
    @Environment(\.displayScale) private var displayScale
    @State private var drawing = false
    @State private var draggingMix = false
    @State private var drawingChatSelection = false
    @State private var textMoveStart: [Double]?
    @State private var textMoveBefore: [AIAnnotation]?
    @State private var draggedTextIndex: Int?
    @FocusState private var focusedTextIndex: Int?
    /// 裁切拖动：按下时抓到的框和手柄，整段拖动沿用，不跟着重算
    @State private var cropStart: [Double]?
    @State private var cropHandle: CropGeometry.Handle?
    @State private var cropRotationStart: Double?
    @State private var cropViewOffset = CGSize.zero
    @State private var cropOffsetStart = CGSize.zero
    @State private var cropCursor: CropCursor = .arrow
    /// 文字批注的悬停提示：悬在字上时框里浮出「四向箭头」徽标（即梦那种可以拖动的暗示）。
    /// 以前换成自绘的移动光标，用户实测悬过去光标直接看不见了——光标不动，徽标可见。
    @State private var hoverTextIndex: Int?
    @State private var textClickCandidate: Int?
    @State private var blankTextClick: CGPoint?
    @State private var textMouseClickCount = 1
    @State private var textMouseDownCaptured = false
    @State private var panStart: CGSize?
    @State private var zoomBase: CGFloat?
    @State private var brushHoverPoint: CGPoint?
    var body: some View {
        GeometryReader {geometry in
            if let photo = store.current, let point = store.sharpDetailPoint {
                SharpDetailView(store: store, photo: photo, point: point)
            } else if let photo=store.current {
                let ratio=displayRatio(photo)
                let w=max(1,min(geometry.size.width-48,(geometry.size.height-48)*ratio))
                let h=w/ratio
                ZStack {
                    if store.inspectorTab == "cutout" && store.cutoutPreview != nil {
                        Canvas { context, size in
                            let cell: CGFloat = 12
                            for row in 0..<Int(ceil(size.height / cell)) {
                                for column in 0..<Int(ceil(size.width / cell)) {
                                    let rect = CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)
                                    context.fill(Path(rect), with: .color((row + column).isMultiple(of: 2) ? .white.opacity(0.8) : .gray.opacity(0.8)))
                                }
                            }
                        }.frame(width:w,height:h)
                    }
                    LocalPhoto(path:displayPath(photo)).frame(width:w,height:h)
                    if splitActive {
                        let x=w*store.splitPosition
                        LocalPhoto(path:photo.imported.original).frame(width:w,height:h)
                            .mask(alignment:.leading) {Rectangle().frame(width:x)}
                        Rectangle().fill(.white).frame(width:1.5,height:h).position(x:x,y:h/2).shadow(radius:2)
                        Image(systemName:"chevron.left.chevron.right").font(.system(size:11,weight:.semibold))
                            .foregroundStyle(.black).frame(width:30,height:30).background(.white,in:Circle()).shadow(radius:3)
                            .position(x:x,y:h/2)
                        HStack {
                            canvasLabel("原图").opacity(store.splitPosition>0.08 ? 1 : 0)
                            Spacer()
                            canvasLabel("调整后").opacity(store.splitPosition<0.92 ? 1 : 0)
                        }.frame(width:w,height:h,alignment:.top)
                    }
                    // AI 改图页不画选区，但已经画好的选区要留着看得见：否则切回来不知道这次会改哪一块。
                    if (store.repairEnabled || (store.floatingEditOpen || store.inspectorTab == "aiedit")), store.usesSelectionParts, store.repairDraft == nil, store.repairMaskOverlay == nil, let overlay = store.selectionOverlay {
                        LocalPhoto(path: overlay).frame(width: w, height: h).allowsHitTesting(false)
                    }
                    if store.usesSelectionParts, let b = store.selectionDraftBox {
                        Rectangle().stroke(store.selectionSubtract ? Color.orange : .white, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            .frame(width: w*(b[2]-b[0]), height: h*(b[3]-b[1])).position(x: w*(b[0]+b[2])/2, y: h*(b[1]+b[3])/2)
                            .allowsHitTesting(false)
                    }
                    // 即梦标记只有点和框：自己在画面上画标记，不去分割照片。
                    if store.supportsJimengSelection && (store.selectionForAI || (store.floatingEditOpen || store.inspectorTab == "aiedit")), store.repairDraft == nil { markShapes(w: w, h: h) }
                    if store.supportsJimengSelection && (store.selectionForAI || (store.floatingEditOpen || store.inspectorTab == "aiedit")) {
                        annotationShapes(w: w, h: h)
                        annotationTextFields(w: w, h: h)
                    }
                    // 每个标记钉一个编号，跟即梦一样：提示词里说「标记1」时，画面上能对上号。
                    if store.supportsJimengSelection, (store.selectionForAI || (store.floatingEditOpen || store.inspectorTab == "aiedit")), store.repairDraft == nil {
                        ForEach(Array(store.selectionParts.filter(\.isNumberedAIMarker).enumerated()), id: \.offset) { index, part in
                            // 框的编号钉在左上角，不挡住框里的东西；点和画笔仍在中心。
                            let anchor: CGPoint = part.box.map { b in
                                CGPoint(x: min(max(b[0] * w + 11, 12), max(w - 12, 12)),
                                        y: min(max(b[1] * h + 11, 12), max(h - 12, 12)))
                            } ?? CGPoint(x: part.center[0] * w, y: part.center[1] * h)
                            Text("\(index + 1)")
                                .font(.system(size: 11, weight: .bold)).monospacedDigit()
                                .foregroundStyle(Color(red: 0.03, green: 0.16, blue: 0.19))
                                .frame(width: 19, height: 19)
                                .background(Circle().fill(Color(red: 0.36, green: 0.9, blue: 1)))
                                .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 1))
                                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                                .position(anchor)
                                .allowsHitTesting(false)
                        }
                    }
                    if store.inspectorTab == "adjust", store.localRegion != nil, store.overlay.isEmpty, !splitActive,
                       let outline = store.localOutline {
                        LocalPhoto(path: outline).frame(width: w, height: h).allowsHitTesting(false)
                    }
                    if (store.repairEnabled || (store.inspectorTab == "chat" && store.repairTool != "box")) && store.repairDraft == nil && store.repairMaskOverlay == nil {
                        repairShapes(w:w,h:h)
                    }
                    // 只有对话页还需要这个白框标出「这次会改哪一块」；
                    // 选区／移除页画完的框已经合成了红色选区图，再压一个白框就是多余的那道线。
                    if store.inspectorTab == "chat", let box=store.selectionBox, store.repairTool == "box",
                       store.repairDraft == nil, store.selectionOverlay == nil, store.repairMaskOverlay == nil {
                        Rectangle().stroke(.white,lineWidth:1).background(.white.opacity(0.08))
                            .frame(width:w*(box[2]-box[0]),height:h*(box[3]-box[1]))
                            .position(x:w*(box[0]+box[2])/2,y:h*(box[1]+box[3])/2)
                    }
                    // 裁切页：框出要留下的范围，外面压暗。确定之后框收起来，画面就是裁好的样子。
                    if store.inspectorTab == "crop", store.cropEditing {
                        CropOverlay(size: CGSize(width: w, height: h),
                                    box: store.cropDraft ?? [0, 0, 1, 1],
                                    rotating: store.rotationEditing,
                                    pixels: PhotoSize.pixels(displayPath(photo)))
                    }
                    if store.inspectorTab == "crop", !store.cropEditing, store.rotationEditing {
                        RotationGrid(size: CGSize(width: w, height: h))
                    }
                    // PS / Lightroom 风格实时等比例笔刷圆圈光标（[ / ] 调大小即时可见）
                    if store.repairEnabled && store.repairTool == "brush" && !store.spacePanning,
                       let pt = brushHoverPoint {
                        let diameter = max(8, CGFloat(store.brushSize) * 2 * w)
                        Circle()
                            .stroke(Color.black.opacity(0.65), lineWidth: 2.2)
                            .overlay(Circle().stroke(store.selectionSubtract ? Color.orange : Color.white.opacity(0.92), lineWidth: 1.2))
                            .frame(width: diameter, height: diameter)
                            .position(pt)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width:w,height:h)
                .overlay {
                    if store.layerCanvasEditable, let recipe = store.layerRecipe, let layer = store.activeLayer {
                        LayerDragSurface(store: store, recipe: recipe, layer: layer)
                            .id(layer.id)
                    }
                }
                .offset(store.cropEditing && store.cropExpanded ? cropViewOffset : .zero)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        brushHoverPoint = (store.repairEnabled && store.repairTool == "brush") ? location : nil
                        if store.annotationEditingEnabled, store.repairTool == "text", store.editingAnnotationIndex == nil {
                            hoverTextIndex = AnnotationTextLayout.hitTest(location, in: CGSize(width: w, height: h), annotations: store.aiAnnotations)
                        } else {
                            hoverTextIndex = nil
                        }
                    case .ended:
                        brushHoverPoint = nil
                        hoverTextIndex = nil
                    }
                }
                .onChange(of: store.editingAnnotationIndex) { _, _ in
                    textClickCandidate = nil
                    blankTextClick = nil
                    textMouseDownCaptured = false
                    textMouseClickCount = 1
                    hoverTextIndex = nil
                }
                .gesture(DragGesture(minimumDistance:0).onEnded {value in
                    if panStart != nil { panStart = nil; return }
                    if store.layerCanvasEditable { return }
                    if store.targetedMixChannel != nil || draggingMix {
                        if draggingMix { store.moveTargetedMix(vertical: value.translation.height, ended: true) }
                        draggingMix = false
                        return
                    }
                    if store.inspectorTab == "crop" || store.layerCanvasEditable { return }
                    if drawingChatSelection { drawingChatSelection = false; return }
                    let tap=hypot(value.translation.width,value.translation.height)<4
                    let point=[Double(min(1,max(0,value.location.x/w))),Double(min(1,max(0,value.location.y/h)))]
                    if store.annotationEditingEnabled && ["ink", "arrow", "text"].contains(store.repairTool) {
                        if store.repairTool == "text" {
                            let hit = AnnotationTextLayout.hitTest(value.startLocation, in: CGSize(width: w, height: h), annotations: store.aiAnnotations)
                            if tap {
                                // 单击只选择或取消选择，双击才创建或编辑文字。
                                if let hit {
                                    blankTextClick = nil
                                    let isDoubleTap = AnnotationTextRules.isDoubleClick(clickCount: textMouseClickCount, hit: hit, previousHit: textClickCandidate)
                                    textClickCandidate = isDoubleTap ? nil : hit
                                    applyTextClick(AnnotationTextRules.click(hit: hit, doubleTap: isDoubleTap),
                                                   at: point)
                                } else {
                                    textClickCandidate = nil
                                    let double = AnnotationTextRules.isDoubleBlank(clickCount: textMouseClickCount, point: value.startLocation, previous: blankTextClick)
                                    blankTextClick = double ? nil : value.startLocation
                                    applyTextClick(AnnotationTextRules.click(hit: nil, doubleTap: double), at: point)
                                }
                            } else if let index = draggedTextIndex {
                                // 拖完保持选中，接着还能改颜色、接着再拖。
                                store.activeAnnotationIndex = index
                                if let before = textMoveBefore { store.recordAnnotationChange("移动文字", before: before) }
                                textClickCandidate = nil
                                blankTextClick = nil
                            }
                            textMouseDownCaptured = false; textMouseClickCount = 1
                            draggedTextIndex = nil; textMoveStart = nil; textMoveBefore = nil
                        } else if store.annotationDraft.count >= 2 && !tap {
                            let before = store.aiAnnotations
                            store.aiAnnotations.append(AIAnnotation(kind: store.repairTool, points: store.annotationDraft, color: store.annotationColor))
                            store.recordAnnotationChange("添加批注", before: before)
                        }
                        store.annotationDraft = []
                        return
                    }
                    if store.repairEnabled && store.usesSelectionParts {
                        guard !store.busy, store.repairDraft == nil else {return}
                        if store.repairTool == "object" { if tap { store.repairPoint=point; store.commitSelectionPart() } }
                        else if store.repairTool == "mark" && tap { store.selectionDraftBox = nil; store.repairPoint = point; store.commitSelectionPart() }
                        else { drawing=false; store.commitSelectionPart() }
                        return
                    }
                    if store.repairEnabled {
                        guard !store.busy, store.repairDraft == nil else {return}
                        if store.inspectorTab == "cutout" && store.cutoutPreview != nil { return }
                        if store.repairTool == "object" && tap {
                            store.repairPoint=point;store.updateRepairBounds()
                            if store.inspectorTab == "cutout" { store.previewCutout() } else { store.previewRepairMask() }
                        } else if store.repairTool == "brush" || store.repairTool == "lasso" {
                            drawing=false;store.updateRepairBounds()
                        }
                        return
                    }
                    if store.inspectorTab == "chat", tap, store.selectionBox != nil {
                        store.clearRepairSelection()
                        return
                    }
                    // 调整页里点一下照片：选中所在区域做局部调整。
                    guard store.inspectorTab == "adjust", !splitActive, tap else {return}
                    store.pickRegion(x:point[0],y:point[1])
                }.onChanged {value in
                    if store.targetedMixChannel != nil {
                        if !draggingMix {
                            draggingMix = true
                            store.beginTargetedMix(x: value.startLocation.x / w, y: value.startLocation.y / h)
                        }
                        store.moveTargetedMix(vertical: value.translation.height)
                        return
                    }
                    if store.inspectorTab == "crop" || store.layerCanvasEditable { return }
                    if splitActive {store.splitPosition=min(1,max(0,value.location.x/w));return}
                    if store.canvasZoom > 1.05 && (store.spacePanning || (!store.repairEnabled && !store.annotationEditingEnabled && store.targetedMixChannel == nil)) {
                        if hypot(value.translation.width, value.translation.height) >= 4 || panStart != nil {
                            if panStart == nil { panStart = store.canvasPan }
                            let base = panStart ?? .zero
                            let maxX = w * (store.canvasZoom - 1) * 0.65
                            let maxY = h * (store.canvasZoom - 1) * 0.65
                            store.canvasPan = CGSize(
                                width: min(maxX, max(-maxX, base.width + value.translation.width * store.canvasZoom)),
                                height: min(maxY, max(-maxY, base.height + value.translation.height * store.canvasZoom))
                            )
                            return
                        }
                    }
                    if store.inspectorTab == "chat", !store.repairEnabled, !store.controlsBlocked, !store.chatting {
                        guard hypot(value.translation.width,value.translation.height)>=4 || drawingChatSelection else { return }
                        if !drawingChatSelection { drawingChatSelection=true;store.beginChatSelection() }
                        let clamp:(CGFloat)->Double={Double(min(1,max(0,$0)))}
                        store.updateChatSelection(from:[clamp(value.startLocation.x/w),clamp(value.startLocation.y/h)],
                                                  to:[clamp(value.location.x/w),clamp(value.location.y/h)])
                        return
                    }
                    // AI 改图页上标记也要能拖：那一页 repairEnabled 是 false，
                    // 但「写完字顺手挪一下」多半就发生在回到这一页之后。
                    guard store.repairEnabled || store.annotationEditingEnabled, !store.busy, store.repairDraft == nil else {return}
                    let clamp:(CGFloat)->Double={Double(min(1,max(0,$0)))}
                    let point=[clamp(value.location.x/w),clamp(value.location.y/h)]
                    if store.annotationEditingEnabled && store.repairTool == "text" {
                        if !textMouseDownCaptured {
                            let event = NSApp.currentEvent
                            if let event, [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(event.type) {
                                textMouseClickCount = event.clickCount
                            } else {
                                textMouseClickCount = 1
                            }
                            textMouseDownCaptured = true
                        }
                        if draggedTextIndex == nil, let hit = AnnotationTextLayout.hitTest(value.startLocation, in: CGSize(width: w, height: h), annotations: store.aiAnnotations) {
                            if store.editingAnnotationIndex == nil { NSApp.keyWindow?.makeFirstResponder(nil) }
                            draggedTextIndex = hit
                            textMoveBefore = store.aiAnnotations
                            textMoveStart = store.aiAnnotations[hit].points.first
                            store.activeAnnotationIndex = hit
                            store.annotationColor = store.aiAnnotations[hit].color
                        }
                        if hypot(value.translation.width, value.translation.height) >= 4,
                           let index = draggedTextIndex, let start = textMoveStart, store.aiAnnotations.indices.contains(index) {
                            // 一拖就离开输入框：拖的是位置，不是在选字。
                            if store.editingAnnotationIndex == index { store.finishAnnotationText() }
                            store.aiAnnotations[index].points = [[min(1, max(0, start[0] + value.translation.width / w)),
                                                                  min(1, max(0, start[1] + value.translation.height / h))]]
                        }
                        return
                    }
                    if store.annotationEditingEnabled && ["ink", "arrow"].contains(store.repairTool) {
                        let start = [clamp(value.startLocation.x/w), clamp(value.startLocation.y/h)]
                        if store.repairTool == "arrow" { store.annotationDraft = [start, point] }
                        else if store.annotationDraft.isEmpty { store.annotationDraft = [start, point] }
                        else if store.annotationDraft.count < 5000 { store.annotationDraft.append(point) }
                        return
                    }
                    guard store.repairEnabled else { return }
                    switch store.repairTool {
                    case "brush":
                        // 每次按下开始一笔新的轨迹；多笔累加，「重新选择」清空。
                        if !drawing {drawing=true;store.repairMaskOverlay=nil;store.repairStrokes.append([point])}
                        else if let last=store.repairStrokes.last?.last,hypot(last[0]-point[0],last[1]-point[1])>0.002 {
                            store.repairStrokes[store.repairStrokes.count-1].append(point)
                        }
                    case "lasso":
                        if !drawing {drawing=true;store.repairMaskOverlay=nil;store.repairPolygon=[point]}
                        else if let last=store.repairPolygon.last,hypot(last[0]-point[0],last[1]-point[1])>0.004 {store.repairPolygon.append(point)}
                    case "box", "mark":
                        guard hypot(value.translation.width, value.translation.height) >= 4 else { return }
                        store.repairMaskOverlay=nil
                        let x0=clamp(value.startLocation.x/w),y0=clamp(value.startLocation.y/h)
                        let frame=[min(x0,point[0]),min(y0,point[1]),max(x0,point[0]),max(y0,point[1])]
                        if store.usesSelectionParts { store.selectionDraftBox=frame } else { store.selectionBox=frame }
                    default: break
                    }
                })
                .scaleEffect(store.inspectorTab == "crop" ? 1 : store.canvasZoom)
                .offset(store.inspectorTab == "crop" ? .zero : store.canvasPan)
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged { scale in
                            guard store.inspectorTab != "crop" else { return }
                            if zoomBase == nil { zoomBase = store.canvasZoom }
                            let next = min(4.0, max(1.0, (zoomBase ?? 1.0) * scale))
                            store.setCanvasZoom(next)
                            if next <= 1.02 { store.canvasPan = .zero }
                        }
                        .onEnded { _ in
                            zoomBase = nil
                            if store.canvasZoom < 1.06 {
                                withAnimation(.easeOut(duration: 0.14)) { store.resetCanvasZoom() }
                            }
                        }
                )
                .onTapGesture(count: 2) {
                    guard store.inspectorTab != "crop", !store.repairEnabled, !store.annotationEditingEnabled,
                          !store.layerCanvasEditable, !splitActive else { return }
                    withAnimation(.easeOut(duration: 0.16)) { store.cycleCanvasZoom() }
                }
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .clipped()
                .contextMenu {
                    Button("复制调色参数（⇧⌘C）") { store.copyAdjustments() }
                    Button("粘贴调色参数（⇧⌘V）") { store.pasteAdjustments() }
                        .disabled(store.copiedLook == nil || store.controlsBlocked)
                    Divider()
                    Button(store.showOriginal ? "显示调整后（\\）" : "查看原图（\\）") { store.toggleOriginal() }
                    if store.canvasZoom > 1.05 {
                        Button("适应窗口（⌘0）") { withAnimation(.easeOut(duration: 0.14)) { store.resetCanvasZoom() } }
                    } else {
                        Button("放大至整图的 2 倍（⌘1）") { withAnimation(.easeOut(duration: 0.14)) { store.zoomToDetail() } }
                    }
                    Divider()
                    Button("在访达中显示原图") {
                        if let path = store.current?.imported.original {
                            NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
                        }
                    }
                    Button("导出当前照片…") { store.showExportOptions = true }
                        .disabled(store.controlsBlocked)
                }
                // 裁切页的拖动层：铺满整块画布，从照片外的灰底起手也照样能拖（PS 也是这样）。
                // 只挂在照片矩形上的话，手一偏落在灰底上就完全没反应，看起来就是「框拖不动」。
                .overlay {
                    if store.inspectorTab == "crop", store.cropEditing {
                        cropDragLayer(origin: CGPoint(x: (geometry.size.width - w) / 2 + (store.cropExpanded ? cropViewOffset.width : 0),
                                                    y: (geometry.size.height - h) / 2 + (store.cropExpanded ? cropViewOffset.height : 0)),
                                      size: CGSize(width: w, height: h))
                    }
                }

                .overlay {
                    if store.generationTask != nil {
                        CanvasGeneratingBanner(store: store)
                    }
                }
                .overlay(alignment:.bottom) {
                    // 拖拉直滑杆时在画面上直接给角度，眼睛不用在画面和右栏之间来回找。
                    if store.inspectorTab == "crop", let angle = store.angleDraft {
                        Text(String(format: "%+.1f°", angle))
                            .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.black.opacity(0.55), in: Capsule())
                            .padding(.bottom, 12)
                    } else if store.generationTask == nil && store.inspectorTab != "crop" {
                        // 方案 A：原图 / 对比 悬浮在照片画布正下方居中，不受左侧栏展开/收起影响；裁切页隐藏以免挡住底边手柄。
                        CanvasCompareBar(store: store)
                            .padding(.bottom, 12)
                    }
                }
                .overlay(alignment:.bottomLeading) {
                    if store.inspectorTab == "crop" { canvasLabel(cropHint).padding(10).allowsHitTesting(false) }
                    else if store.inspectorTab == "cutout" {
                        canvasLabel(store.cutoutPreview == nil ? "在照片上点一下要保留的人或物" : "方格表示透明背景 · 可在右侧保存抠图")
                            .padding(10).allowsHitTesting(false)
                    }
                    else if (store.floatingEditOpen || store.inspectorTab == "aiedit") && store.versionPreview != nil {canvasLabel("版本预览，照片未改动").padding(10)}
                    else if store.targetedMixChannel != nil { canvasLabel(store.targetedMixHint).padding(10).allowsHitTesting(false) }
                    else if store.showOriginal {canvasLabel("原图").padding(10)}
                    else if store.repairDraft != nil {canvasLabel(store.repairShowingBefore ? "修复前" : "修复预览").padding(10)}
                    else if (store.floatingEditOpen || store.inspectorTab == "aiedit") && store.selectionOverlay != nil && !store.selectionParts.isEmpty {
                        canvasLabel("参考选区", color: .cyan).padding(10)
                    }
                    else if !store.overlay.isEmpty && !splitActive {
                        canvasLabel(store.overlay.hasPrefix("selection-") ? "选区" : RegionNames.title(store.overlay)+"选区").padding(10)
                    }
                    else if store.repairEnabled && store.usesSelectionParts && store.repairDraft == nil {
                        // 这行提示压在白框／画面上，别再让它吃掉落在左下角的点击。
                        canvasLabel(selectionHint).padding(10).allowsHitTesting(false)
                    }
                }
            } else {
                VStack(spacing:16) {
                    Image(systemName:"photo.on.rectangle.angled").font(.system(size:38,weight:.ultraLight)).foregroundStyle(.secondary)
                    Text("把照片或文件夹拖进来").font(.title3)
                    Text("先选目标照片，再在上方添加参考图").font(.callout).foregroundStyle(.secondary)
                    Button("导入照片…") {store.chooseImport()}.disabled(store.busy)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
        .onGeometryChange(for: SharpDetailSize.self) { geometry in
            SharpDetailSize(canvas: geometry.size, scale: displayScale)
        } action: { store.sharpDetailSize = $0 }
        .onChange(of: store.targetedMixChannel) { _, _ in draggingMix = false }
        .onChange(of: store.cropEditing) { _, _ in cropViewOffset = .zero }
        .onChange(of: store.activeAnnotationIndex) { _, index in
            if index == nil { draggedTextIndex = nil; textMoveStart = nil }
        }
        // 「是不是在输入」放在 store 里：右侧「改文字」按钮和画面双击走同一条路。
        .onChange(of: store.editingAnnotationIndex) { _, index in
            Task { @MainActor in
                await Task.yield()
                if store.editingAnnotationIndex == index { focusedTextIndex = index }
            }
        }
        .onChange(of: focusedTextIndex) { old, new in
            // 点到别处丢了焦点＝这一段输入结束，空框顺手收掉。
            guard new == nil, let editing = store.editingAnnotationIndex, editing == old else { return }
            store.finishAnnotationText()
        }
        // 换工具、换照片时把没写完的那一段收尾，免得回来还挂在输入状态。
        .onChange(of: store.repairTool) { _, _ in store.finishAnnotationText() }
        .onChange(of: store.current?.parameters.angle) { _, _ in cropViewOffset = .zero }
        .onChange(of: store.currentID) { _, _ in cropViewOffset = .zero }
        .dropDestination(for:URL.self) {urls,_ in store.importURLs(urls);return true}
    }

    /// 画面显示比例：按裁切和旋转后实际要出的形状算，裁切页里仍显示完整画面以便重新框。
    private func displayRatio(_ photo: PhotoRecord) -> CGFloat {
        if (store.floatingEditOpen || store.inspectorTab == "aiedit"), !store.showOriginal,
           let path = store.versionPreview, let ratio = PhotoSize.ratio(path) { return ratio }
        // 以渲染出来的预览为准：旋转、自由旋转、裁切都已经算进这张图里了，
        // 自己再按原图比例推一遍，转到 90° 时裁切框就会跑到画面外面（框和照片对不上）。
        if let path = photo.previewPath, let ratio = PhotoSize.ratio(path) { return ratio }
        var width = Double(photo.imported.width), height = Double(photo.imported.height)
        if !store.cropPreviewing {
            if let crop = photo.parameters.crop, crop[2] > 0, crop[3] > 0 {
                width *= crop[2]; height *= crop[3]
            }
            if Int(photo.parameters.rotation) % 180 == 90 { swap(&width, &height) }
        }
        guard width > 0, height > 0 else { return 1 }
        return CGFloat(width / height)
    }

    /// 画笔轨迹（半透明红，粗细即笔刷大小）、套索轮廓、点选位置。
    @ViewBuilder private func repairShapes(w:CGFloat,h:CGFloat)->some View {        // 正在画的这一笔：添加用红色，减去用橙色
        let red=store.usesSelectionParts && store.selectionSubtract ? Color.orange : Color(red:0.95,green:0.3,blue:0.3)
        Canvas {context,_ in
            for stroke in store.repairStrokes {
                var path=Path()
                for (i,p) in stroke.enumerated() {
                    let pt=CGPoint(x:p[0]*w,y:p[1]*h)
                    if i==0 {path.move(to:pt);path.addLine(to:pt)} else {path.addLine(to:pt)}
                }
                context.stroke(path,with:.color(red.opacity(0.5)),
                               style:StrokeStyle(lineWidth:2*store.brushSize*w,lineCap:.round,lineJoin:.round))
            }
            if store.repairPolygon.count>1 {
                var path=Path();path.addLines(store.repairPolygon.map {CGPoint(x:$0[0]*w,y:$0[1]*h)})
                if !drawing {path.closeSubpath();context.fill(path,with:.color(red.opacity(0.3)))}
                context.stroke(path,with:.color(.white),style:StrokeStyle(lineWidth:1.5,dash:[5,4]))
            }
            // 抠图预览出来之后就不再画这个点：主体已经抠出来了，红点留在画面上像是没完成。
            if let p=store.repairPoint, !(store.inspectorTab == "cutout" && store.cutoutPreview != nil) {
                let r=CGRect(x:p[0]*w-7,y:p[1]*h-7,width:14,height:14)
                context.fill(Path(ellipseIn:r),with:.color(red));context.stroke(Path(ellipseIn:r),with:.color(.white),lineWidth:2)
            }
        }.frame(width:w,height:h).allowsHitTesting(false)
    }

    /// 即梦标记的样子：框是一块半透明青色的圆角矩形，点是中心一点柔光。
    /// 跟引擎分割出来的选区不同，这里画的就是「我标在哪里」，标完不改照片本身。
    @ViewBuilder private func markShapes(w:CGFloat,h:CGFloat)->some View {
        let tint=Color(red:0.36,green:0.9,blue:1)
        Canvas { context,_ in
            for part in store.selectionParts where part.isNumberedAIMarker {
                let opacity = part.subtract ? 0.12 : 0.2
                if let b=part.box {
                    let rect=CGRect(x:b[0]*w,y:b[1]*h,width:(b[2]-b[0])*w,height:(b[3]-b[1])*h)
                    let path=Path(roundedRect:rect,cornerRadius:4)
                    context.fill(path,with:.color(tint.opacity(opacity)))
                    context.stroke(path,with:.color(tint.opacity(0.95)),style:StrokeStyle(lineWidth:1.5,lineCap:.round))
                }
                if let p=part.point {
                    let center=CGPoint(x:p[0]*w,y:p[1]*h),r:CGFloat=11
                    let ring=CGRect(x:center.x-r,y:center.y-r,width:r*2,height:r*2)
                    context.fill(Path(ellipseIn:ring.insetBy(dx:-6,dy:-6)),with:.color(tint.opacity(0.16)))
                    context.stroke(Path(ellipseIn:ring),with:.color(tint.opacity(0.95)),lineWidth:1.5)
                }
            }
        }.frame(width:w,height:h).allowsHitTesting(false)
    }

    private func annotationShapes(w: CGFloat, h: CGFloat) -> some View {
        let draft = store.annotationDraft.isEmpty ? [] : [AIAnnotation(kind: store.repairTool, points: store.annotationDraft, color: store.annotationColor)]
        return Canvas { context, _ in
            for item in store.aiAnnotations + draft {
                let color: Color = ["red": .red, "yellow": .yellow, "green": .green, "blue": .cyan, "white": .white][item.color] ?? .yellow
                let points = item.points.map { CGPoint(x: $0[0] * w, y: $0[1] * h) }
                guard let first = points.first else { continue }
                if item.kind != "text" && points.count >= 2 {
                    var path = Path(); path.move(to: first)
                    for point in points.dropFirst() { path.addLine(to: point) }
                    if item.kind == "arrow", let end = points.last {
                        let angle = atan2(end.y - first.y, end.x - first.x), length: CGFloat = 12
                        path.move(to: CGPoint(x: end.x - length * cos(angle - 0.55), y: end.y - length * sin(angle - 0.55)))
                        path.addLine(to: end)
                        path.addLine(to: CGPoint(x: end.x - length * cos(angle + 0.55), y: end.y - length * sin(angle + 0.55)))
                    }
                    context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: max(2, min(w, h) / 250), lineCap: .round, lineJoin: .round))
                }
            }
        }.frame(width: w, height: h).allowsHitTesting(false)
    }

    private func annotationTextFields(w: CGFloat, h: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(store.aiAnnotations.enumerated()), id: \.offset) { index, item in
                if item.kind == "text", let p = item.points.first {
                    annotationTextRow(index, point: p, w: w, h: h)
                }
            }
        }.frame(width: w, height: h).allowsHitTesting(store.editingAnnotationIndex != nil)
    }

    /// 一段文字批注的完整外观（底、描边、光标、位置）。单独拆成方法，
    /// 否则整棵视图树塞在一个 body 里，编译器类型推断会超时。
    @ViewBuilder private func annotationTextRow(_ index: Int, point p: [Double], w: CGFloat, h: CGFloat) -> some View {
        let color: Color = annotationColor(item: store.aiAnnotations[index])
        let fontSize = AnnotationTextLayout.fontSize(CGSize(width: w, height: h))
        let fieldWidth = AnnotationTextLayout.fieldWidth(store.aiAnnotations[index], size: CGSize(width: w, height: h))
        Group {
            if store.editingAnnotationIndex == index {
                TextField("输入文字", text: annotationTextBinding(index))
                    .textFieldStyle(.plain)
                    .focused($focusedTextIndex, equals: index)
                    // 回车只结束输入，不把这条收走：写完还能改颜色、拖动、再点一下改字。
                    .onSubmit { store.finishAnnotationText() }
                    .onExitCommand { store.finishAnnotationText() }
            } else {
                Text(store.aiAnnotations[index].text.isEmpty ? "输入文字" : store.aiAnnotations[index].text)
                    .lineLimit(1).allowsHitTesting(false)
            }
        }
        .font(.system(size: fontSize, weight: .semibold))  // 与 AnnotationTextLayout.font 同一副字，改一处要改另一处
        .foregroundStyle(color)
        .frame(width: fieldWidth, alignment: .leading)
        // 只在字的后面垫一层很淡的底，保证在任何画面上都读得清，又不遮住照片。
        .padding(4).background(.black.opacity(store.activeAnnotationIndex == index ? 0.4 : 0.16), in: RoundedRectangle(cornerRadius: 4))
        .overlay(border(for: index, color: color))
        .position(x: p[0] * w + fieldWidth / 2 + 4, y: p[1] * h + fontSize / 2 + 4)
    }

    /// 选中或悬停时按批注颜色描一圈虚线；平时不描。
    private func border(for index: Int, color: Color) -> some View {
        let active = (store.activeAnnotationIndex == index || hoverTextIndex == index)
            && store.editingAnnotationIndex != index
        return RoundedRectangle(cornerRadius: 4)
            .stroke(active ? color : .clear, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
    }

    private func annotationColor(item: AIAnnotation) -> Color {
        ["red": .red, "yellow": .yellow, "green": .green, "blue": .cyan, "white": .white][item.color] ?? .yellow
    }

    /// 文字框的绑定单独拆出来：内联在视图树里会让编译器推断超时。
    private func annotationTextBinding(_ index: Int) -> Binding<String> {
        Binding(
            get: { index < store.aiAnnotations.count ? store.aiAnnotations[index].text : "" },
            set: { value in
                guard index < store.aiAnnotations.count else { return }
                store.aiAnnotations[index].text = String(value.prefix(200))
            }
        )
    }

    /// 单击只选中或取消选择，双击创建或修改文字。
    private func applyTextClick(_ action: AnnotationTextClick, at point: [Double]) {
        switch action {
        case .deselect: store.selectAnnotationText(nil)
        case .select(let index): store.selectAnnotationText(index)
        case .edit(let index): store.beginEditingAnnotationText(index)
        case .create: store.finishAnnotationText(); store.addAnnotationText(at: point)
        }
    }

    /// 修复、看选区或整张看原图时不叠加滑动对比，避免两种对比同时出现。
    /// 裁切页也不叠加：对比线会挡在裁切框上。
    private var splitActive: Bool {
        store.inspectorTab != "crop"
            && store.splitCompare && !store.showOriginal && !store.repairEnabled && store.repairDraft == nil && store.overlay.isEmpty
            && !((store.floatingEditOpen || store.inspectorTab == "aiedit") && !store.selectionParts.isEmpty)
    }

    /// 裁切页铺满画布的拖动层：坐标从画布换算到照片，落在灰色留白上也照常算。
    /// 框内拖动＝移动，四角四边＝改大小，其余地方（含照片外的留白）＝重新框。
    private func cropDragLayer(origin: CGPoint, size: CGSize) -> some View {
        func local(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        }
        return Color.clear
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard size.width > 1, size.height > 1 else { return }
                        let from = local(value.startLocation), to = local(value.location)
                        let box = store.cropDraft ?? [0, 0, 1, 1]
                        if cropStart == nil {
                            cropStart = box
                            cropOffsetStart = cropViewOffset
                            cropHandle = CropGeometry.handle(at: from, box: box, size: size,
                                                             freeform: store.cropAspect == "free")
                            if cropHandle == .rotate { cropRotationStart = -(store.current?.parameters.angle ?? 0) }
                        }
                        guard let start = cropStart, let handle = cropHandle else { return }
                        if handle == .rotate, let initial = cropRotationStart {
                            let center = CGPoint(x: (start[0] + start[2] / 2) * size.width,
                                                 y: (start[1] + start[3] / 2) * size.height)
                            let value = initial + CropGeometry.rotationDelta(from: from, to: to, center: center)
                            let wrapped = (value + 180).truncatingRemainder(dividingBy: 360)
                            store.straightenPreview(-(wrapped < 0 ? wrapped + 180 : wrapped - 180))
                            return
                        }
                        store.rotationFrameAnchor = nil
                        if handle == .inside && store.cropExpanded {
                            let opposite = CGPoint(x: from.x - (to.x - from.x), y: from.y - (to.y - from.y))
                            let moved = store.constrainCropDraft(CropGeometry.dragged(start: start, handle: handle, from: from, to: opposite, size: size, freeform: true))
                            store.cropDraft = moved
                            cropViewOffset = CGSize(width: cropOffsetStart.width - (moved[0] - start[0]) * size.width,
                                                    height: cropOffsetStart.height - (moved[1] - start[1]) * size.height)
                        } else {
                            store.cropDraft = store.constrainCropDraft(CropGeometry.dragged(start: start, handle: handle, from: from, to: to, size: size,
                                                                   freeform: store.cropAspect == "free"))
                        }
                    }
                    .onEnded { _ in
                        if cropHandle == .rotate { store.finishStraighten() }
                        cropStart = nil; cropHandle = nil; cropRotationStart = nil
                    }
            )
            .onContinuousHover { phase in
                // 鼠标形状告诉人「这里能拖什么」：手形移动、箭头拉边、十字画框。
                guard case .active(let point) = phase else {
                    if cropCursor != .arrow { cropCursor = .arrow; NSCursor.arrow.set() }
                    return
                }
                let next: CropCursor
                switch CropGeometry.handle(at: local(point), box: store.cropDraft ?? [0, 0, 1, 1], size: size,
                                           freeform: store.cropAspect == "free") {
                case .inside: next = .openHand
                case .left, .right: next = .resizeHorizontal
                case .top, .bottom: next = .resizeVertical
                case .rotate: next = .rotate
                default: next = .crosshair
                }
                if next != cropCursor { cropCursor = next; next.cursor.set() }
            }
    }

    /// 裁切页左下角的一行提示：先把「框怎么动」讲清楚，第一次进来的人不用猜。
    private var cropHint: String {
        guard store.cropEditing else { return "裁切已应用 · 点右栏「重新框选」再裁一次" }
        if store.cropExpanded { return "框内拖动画面 · 四角四边裁切 · 角外旋转" }
        let box = store.cropDraft ?? [0, 0, 1, 1]
        let full = box[0] < 0.002 && box[1] < 0.002 && box[2] > 0.998 && box[3] > 0.998
        return full ? "拖动四角或边缘裁切 · 框内拖出新框 · 角外拖动旋转"
                    : "框内拖＝移动 · 四角四边＝调整大小 · 角外拖＝旋转"
    }

    private func canvasLabel(_ text:String, color: Color = .white)->some View {
        Text(text).font(.caption.weight(.medium)).foregroundStyle(color).padding(.horizontal,9).padding(.vertical,5)
            .background(.black.opacity(0.45),in:Capsule()).padding(10)
    }

    /// 画选区时左下角的一行提示，代替以前压在照片上方的工具条。
    private var selectionHint: String {
        if store.selectionForAI && store.supportsJimengSelection {
            switch store.repairTool {
            case "mark": return "标记：点选位置或拖出方框"
            case "text": return "文字：双击空白写字；拖动文字可移动，双击修改"
            case "arrow": return "箭头：拖动指向要修改的位置"
            case "ink": return "涂画：在照片上画出说明"
            default: break
            }
        }
        let tool: String
        switch store.repairTool {
        case "brush": tool = "画笔"
        case "lasso": tool = "套索"
        case "object": tool = "点选"
        default: tool = "方框"
        }
        let state = store.selectionParts.isEmpty ? "在照片上圈出要处理的部分" : "已画 \(store.selectionParts.count) 笔"
        return tool + "：" + state + (store.selectionSubtract ? "，现在是减去" : "")
    }

    private func displayPath(_ photo:PhotoRecord)->String {
        // 「原图」永远压在最前：AI 改图页正在看某个版本时，按原图也得真能看回原图。
        if store.showOriginal {return photo.imported.original}
        if (store.floatingEditOpen || store.inspectorTab == "aiedit"), let version = store.versionPreview {return version}
        if let draft = store.repairDraft, draft.photoID == photo.id {
            return store.repairShowingBefore ? draft.beforePath : draft.previewPath
        }
        if store.inspectorTab == "cutout", let path=store.cutoutPreview {return path}
        if store.repairEnabled,let path=store.repairMaskOverlay {return path}
        if !store.overlay.isEmpty, let path=store.manualOverlay {return path}
        if !photo.parameters.hasGeometry, let overlay=store.analysis?.overlays[store.overlay] {return overlay}
        return photo.previewPath ?? photo.imported.original
    }
}

/// 方案 A：永远居中在照片画布底部的「原图 / 对比」悬浮毛玻璃胶囊。
private struct CanvasCompareBar: View {
    @Bindable var store: WorkspaceStore

    private func chip(_ title: String, _ icon: String, _ isOn: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 12, weight: isOn ? .semibold : .medium)).fixedSize()
            }
            .foregroundStyle(isOn ? Color.white : Color.white.opacity(0.84))
            .padding(.horizontal, 11).frame(height: 26)
            .background(isOn ? Color(red: 0.20, green: 0.49, blue: 0.75).opacity(0.90) : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    var body: some View {
        HStack(spacing: 2) {
            chip("原图", "circle.lefthalf.filled", store.showOriginal, help: "按 \\ 切换原图") {
                store.toggleOriginal()
            }
            Rectangle().fill(Color.white.opacity(0.16)).frame(width: 1, height: 14).padding(.horizontal, 2)
            chip("对比", "rectangle.split.2x1", store.splitCompare && !store.grid,
                 help: store.compareAvailable ? "拖动分隔线对比原图与调整后" : "请先完成当前工具") {
                store.toggleCompare()
            }
            .disabled(!store.compareAvailable)
            .opacity(store.compareAvailable ? 1 : 0.45)
        }
        .padding(3)
        .background(.ultraThinMaterial.opacity(0.92), in: Capsule())
        .background(Color.black.opacity(0.42), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
    }
}

/// AI 生成期间在主画布中央显示的明显状态浮层（轻暗幕 + 呼吸紫光 + 已耗时 + 取消）。
private struct CanvasGeneratingBanner: View {
    @Bindable var store: WorkspaceStore
    @State private var startedAt = Date()
    @State private var pulse = false

    var body: some View {
        ZStack {
            Color.black.opacity(pulse ? 0.34 : 0.20)
                .allowsHitTesting(false)
                .animation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true), value: pulse)

            TimelineView(.periodic(from: startedAt, by: 1.0)) { context in
                let seconds = max(0, Int(context.date.timeIntervalSince(startedAt)))
                HStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AI 正在生成新版本…")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("已耗时 \(seconds)s · 通常需要十几秒到一分钟")
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.76))
                    }
                    if let id = store.aiEditMessageID {
                        Button("取消") { store.cancelGeneration(id) }
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10).frame(height: 26)
                            .background(Color.white.opacity(0.16), in: Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 1))
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(.ultraThinMaterial, in: Capsule())
                .background(Color(red: 0.19, green: 0.13, blue: 0.34).opacity(0.72), in: Capsule())
                .overlay(Capsule().stroke(ToolAccent.ai.border.opacity(pulse ? 0.85 : 0.45), lineWidth: 1.2))
                .shadow(color: ToolAccent.ai.border.opacity(0.28), radius: 18, y: 4)
            }
        }
        .onAppear {
            startedAt = Date()
            pulse = true
        }
    }
}

/// 裁切页的鼠标形状，让人一眼看出这里是移动、拉边还是重新框。
enum CropCursor {
    case arrow, crosshair, openHand, resizeHorizontal, resizeVertical, rotate

    private static let rotateCursor: NSCursor = {
        guard let image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "旋转") else { return .crosshair }
        image.size = NSSize(width: 20, height: 20)
        return NSCursor(image: image, hotSpot: NSPoint(x: 10, y: 10))
    }()

    var cursor: NSCursor {
        switch self {
        case .arrow: return .arrow
        case .crosshair: return .crosshair
        case .openHand: return .openHand
        case .resizeHorizontal: return .resizeLeftRight
        case .resizeVertical: return .resizeUpDown
        case .rotate: return Self.rotateCursor
        }
    }
}

/// 画布缩放控件：主流修图软件风格（适应 / 百分比），高对比浅白文字 + 深灰胶囊底。
struct CanvasZoomMenu: View {
    let store: WorkspaceStore
    private var detail: Bool { store.sharpDetailPoint != nil }
    private var crop: Bool { store.inspectorTab == "crop" }
    private var title: String {
        if detail { return "细节" }
        if crop || store.canvasZoom <= 1.05 { return "适应" }
        return "\(Int((Double(store.canvasZoom) * 100).rounded()))%"
    }

    var body: some View {
        Menu {
            Button("适应窗口　⌘0") { store.resetCanvasZoom() }
            Divider()
            Section("缩放比例") {
                ForEach([1.5, 2.0, 3.0, 4.0], id: \.self) { factor in
                    Button("\(Int(factor * 100))%") {
                        withAnimation(.easeOut(duration: 0.14)) { store.setCanvasZoom(CGFloat(factor)) }
                    }
                }
            }
        } label: {
            HStack(spacing: 4.5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.80))
                Text(title)
                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.94))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.60))
            }
            .padding(.horizontal, 9)
            .frame(height: 26)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .tint(Color.white.opacity(0.92))
        .fixedSize()
        .disabled(store.grid || store.current == nil || crop)
        .opacity((store.grid || store.current == nil || crop) ? 0.45 : 1)
        .accessibilityLabel("画布缩放：" + title)
        .help(detail ? "锐化细节预览中，选择比例可返回画布" : "画布缩放（双击照片切换适应与放大）")
    }
}

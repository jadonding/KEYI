import InputMethodKit

/// 文字上屏与组字状态收尾：提交给宿主、清空标记文字、释放归属、显示候选。
extension InputSession {
    /// Sends committed text to the client exactly once, guarding against the
    /// re-entrant callbacks that a remote `insertText` can trigger.
    func commitToClient(_ text: String, client: any IMKTextInput) {
        guard !isDeliveringToClient else { return }
        // Drop the composition state before touching the client so a callback
        // arriving during insertText cannot see a half-committed composition.
        resetCompositionState()
        isDeliveringToClient = true
        defer { isDeliveringToClient = false }
        // The commit replaces the client's own marked text (`replacesMarkedText`).
        // Clearing the marked text with a separate empty setMarkedText first would
        // relocate the insertion point and can deliver the text twice.
        client.insertText(text, replacementRange: Self.replacesMarkedText)
        noteTyped(text, client: client)
        keyCommitLog? += text
        KeyiCandidatePanel.hideForSession(owner: ownerIdentifier)
    }

    /// Commits the pinyin letters. With `joiningHeldSentence` (Enter while typing
    /// pinyin) the letters join the held sentence when the controller owns it.
    func commitRawInput(client: any IMKTextInput, joiningHeldSentence: Bool = false) {
        let rawInput = stripAddressShownPrefix(rimeSession.rawInput)
        if rawInput.isEmpty {
            clearComposition(updateClient: true, client: client)
            return
        }
        if joiningHeldSentence {
            rimeSession.clear()
            releaseCompositionOwnership()
            if automaticTranslation.takeCommit(rawInput) { return }
            commitToClient(rawInput, client: client)
            return
        }
        commitToClient(rawInput, client: client)
        rimeSession.clear()
    }

    func commitPendingComposition(client: any IMKTextInput) {
        guard ownsComposition(client), hasMarkedText else {
            return
        }
        commitRawInput(client: client)
    }

    func clearComposition(
        updateClient: Bool = false,
        client: (any IMKTextInput)? = nil
    ) {
        rimeSession.clear()
        if updateClient, let client {
            // Redraws what stays: the held sentences, or nothing.
            currentPreedit = ""
            redrawMarked(client: client)
        }
        resetCompositionState()
        KeyiCandidatePanel.hideForSession(owner: ownerIdentifier)
    }

    /// 上屏和重画标记文字时给宿主的替换范围：不指定（NSNotFound），由宿主替换它自己记的那段标记文字
    /// （没有标记文字时插在光标处），鼠须管等输入法都这样。不能把 `client.markedRange()` 读回来的范围
    /// 再交回去：Chromium/Electron 的这个范围是渲染进程晚一步才报的，连着按键（尤其是退格，标记文字
    /// 在变短）时读到的还是上一下的，比真正的标记文字长或位置不对；宿主照着它先选中再替换，
    /// 前面已经上屏的字就跟着没了（用户 2026-12-01「删一小部分，整段没了」）。
    /// `markedRange()` 只用来读：定位候选窗、核对标记文字还归不归我们。
    static let replacesMarkedText = NSRange(location: NSNotFound, length: 0)

    func resetCompositionState() {
        addressShownPrefix = ""
        currentPreedit = ""
        currentCandidates = []
        displayOrder = nil
        highlightedIndex = 0
        candidateCursor = 0
        hasMarkedText = false
        drawnHeldText = ""
        compositionClient = nil
    }

    func releaseCompositionOwnership() {
        addressShownPrefix = ""
        currentPreedit = ""
        currentCandidates = []
        displayOrder = nil
        highlightedIndex = 0
        candidateCursor = 0
        compositionClient = nil
    }

    func presentCandidates(client: any IMKTextInput, recheck: Bool = true) {
        let items = currentCandidates.map {
            KeyiCandidateItem(text: $0, comment: nil)
        }
        // Anchor the panel to the caret inside the marked text when the client
        // can report it, so the window follows the insertion point instead of a
        // fixed index. When there is no marked range the client's own selection
        // is the caret; the document start is never a valid fallback because it
        // would park the window at the top of the document.
        var lineRect = NSRect.zero
        let markedRange = client.markedRange()
        let anchorIndex: Int
        compositionStartRect = .zero
        var reportedStart = NSRect.zero
        if markedRange.location != NSNotFound, markedRange.length > 0 {
            reportedStart = Self.lineRect(client: client, index: markedRange.location)
            // The marked text is the held sentences followed by the pinyin.
            // 不带前缀的网址那一项高亮时整段画成网址，面板跟着末尾。
            let caretInMarked = domainOfferMarkedText(client: client) != nil
                ? markedRange.length
                : automaticTranslation.heldText.utf16count + candidateCursor
            anchorIndex = markedRange.location + min(max(caretInMarked - 1, 0), markedRange.length - 1)
        } else {
            let selectedRange = client.selectedRange()
            anchorIndex = selectedRange.location == NSNotFound
                ? NSNotFound
                : max(selectedRange.location - 1, 0)
        }
        guard anchorIndex != NSNotFound else {
            KeyiCandidatePanel.showForSession(
                preedit: currentPreedit,
                items: items,
                highlightedIndex: highlightedIndex,
                caretRect: .zero,
                owner: ownerIdentifier
            )
            return
        }
        _ = client.attributes(
            forCharacterIndex: anchorIndex,
            lineHeightRectangle: &lineRect
        )
        if !KeyiPanelLayout.isUsableCaret(lineRect) {
            Self.logger.info("caret unavailable; reusing last caret usable=\(KeyiPanelLayout.isUsableCaret(self.previewCaretRect), privacy: .public)")
        }
        lineRect = KeyiPanelLayout.resolvedCaret(reported: lineRect, lastKnown: previewCaretRect)
        // 对照浮层复用同一锚点，显示在光标下方。
        if KeyiPanelLayout.isUsableCaret(lineRect) { previewCaretRect = lineRect }
        if markedRange.location != NSNotFound, markedRange.length > 0 {
            compositionStartRect = startRect(reported: reportedStart, marked: markedRange, caret: lineRect)
        }
        KeyiCandidatePanel.showForSession(
            preedit: currentPreedit,
            items: items,
            highlightedIndex: highlightedIndex,
            caretRect: lineRect,
            startRect: compositionStartRect,
            owner: ownerIdentifier
        )
        if recheck { scheduleAnchorRecheck(client: client) }
    }
}

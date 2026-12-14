import Cocoa
@preconcurrency import InputMethodKit

@objc(AvroKeyboardController)
@MainActor
class AvroKeyboardController: IMKInputController, @unchecked Sendable {

    nonisolated(unsafe) private var currentClient: (any IMKTextInput)?
    private var prevSelected: Int = -1
    private var composedBuffer = ""
    private var currentCandidates: [String] = []
    private var selectedCandidateIndex: Int = 0
    private var prefixStr: String = ""
    private var termStr: String = ""
    private var suffixStr: String = ""
    private var usedArrowKeys = false

    @objc override init!(server: IMKServer!, delegate: Any!, client inputClient: Any!) {
        super.init(server: server, delegate: delegate, client: inputClient)
        self.currentClient = inputClient as? (any IMKTextInput)
    }

    @objc nonisolated override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        self.currentClient = sender as? (any IMKTextInput)
        MainActor.assumeIsolated {
            CandidatesPanel.shared.delegate = self
        }
    }

    @objc override func deactivateServer(_ sender: Any!) {
        commitComposition(sender)
        super.deactivateServer(sender)
    }

    // MARK: - Candidate Finding

    private func findCurrentCandidates() {
        currentCandidates.removeAll()
        // A new list starts with the first candidate selected; the previous
        // list's index may be out of range for this one.
        selectedCandidateIndex = 0
        prevSelected = -1
        guard !composedBuffer.isEmpty else { return }

        let regexPattern = "(^(?::`|\\.`|[-\\]\\\\~!@#&*()_=+\\[{}'\";<>/?|.,])*?(?=(?:,{2,}))|^(?::`|\\.`|[-\\]\\\\~!@#&*()_=+\\[{}'\";<>/?|.,])*)(.*?(?:,,)*)((?::`|\\.`|[-\\]\\\\~!@#&*()_=+\\[{}'\";<>/?|.,])*$)"

        guard let regex = try? NSRegularExpression(pattern: regexPattern),
              let match = regex.firstMatch(
                  in: composedBuffer,
                  range: NSRange(composedBuffer.startIndex..., in: composedBuffer)),
              match.numberOfRanges > 3 else {
            return
        }

        let nsString = composedBuffer as NSString
        self.prefixStr = AvroParser.shared.parse(nsString.substring(with: match.range(at: 1)))
        self.termStr = nsString.substring(with: match.range(at: 2))
        self.suffixStr = AvroParser.shared.parse(nsString.substring(with: match.range(at: 3)))

        let suggestions = SuggestionEngine.shared.getList(self.termStr)
        let useDict = UserDefaults.standard.bool(for: .includeDictionary)

        if !suggestions.isEmpty {
            currentCandidates = suggestions

            var prevString: String?
            if useDict {
                prevString = CacheManager.shared.string(forKey: self.termStr)
            }

            for i in 0..<currentCandidates.count {
                let item = currentCandidates[i]
                if useDict, let prev = prevString, item == prev {
                    prevSelected = i
                }
                currentCandidates[i] = "\(self.prefixStr)\(item)\(self.suffixStr)"
            }

            // Emoticons
            if composedBuffer != self.termStr && useDict {
                if let smiley = AutoCorrect.shared.find(composedBuffer) {
                    currentCandidates.insert(smiley, at: 0)
                    // Keep the preselected candidate pointing at the same word.
                    if prevSelected > -1 {
                        prevSelected += 1
                    }
                }
            }

            if prevSelected > -1 {
                selectedCandidateIndex = prevSelected
            }
        } else {
            currentCandidates.append(self.prefixStr)
        }
    }

    nonisolated override func updateComposition() {
        MainActor.assumeIsolated {
            currentClient?.setMarkedText(
                composedBuffer,
                selectionRange: NSRange(location: composedBuffer.utf16.count, length: 0),
                replacementRange: NSRange(location: NSNotFound, length: NSNotFound)
            )
        }
    }

    private func updateCandidatesPanel() {
        if !currentCandidates.isEmpty {
            if CandidatesPanel.shared.useCustomPanel {
                CandidatesPanel.shared.updateCandidates(currentCandidates)
                CandidatesPanel.shared.show(for: currentClient)

                if prevSelected > -1 {
                    CandidatesPanel.shared.selectCandidate(at: prevSelected)
                }
            } else {
                let defaults = UserDefaults.standard
                if CandidatesPanel.shared.panelType != defaults.integer(for: .candidatePanelType) {
                    CandidatesPanel.shared.reallocate()
                }
                CandidatesPanel.shared.imkUpdateCandidates()
                CandidatesPanel.shared.imkShow(kIMKLocateCandidatesBelowHint)

            // Fallback: some web editors (e.g. Google Docs) report cursor
            // position (0,0), placing the panel at the bottom-left corner.
            // Reposition near the mouse cursor instead.
            let frame = CandidatesPanel.shared.imkCandidateFrame()

            if frame.origin.x < 1, frame.origin.y < 1 {
                var point = NSEvent.mouseLocation
                point.y -= 36
                CandidatesPanel.shared.imkSetCandidateFrameTopLeft(point)
            }

            if prevSelected > -1 {
                for _ in 0..<prevSelected {
                    if CandidatesPanel.shared.panelType == kIMKSingleColumnScrollingCandidatePanel {
                        CandidatesPanel.shared.moveDown(self)
                    } else if CandidatesPanel.shared.panelType == kIMKSingleRowSteppingCandidatePanel {
                        CandidatesPanel.shared.moveRight(self)
                    }
                }
            }
            } // end IMK else
        } else {
            CandidatesPanel.shared.hide()
        }
    }

    // MARK: - IMK Candidate Callbacks (used when custom panel is off)

    @objc nonisolated override func candidates(_ sender: Any!) -> [Any]! {
        MainActor.assumeIsolated { currentCandidates }
    }

    @objc nonisolated override func candidateSelectionChanged(_ candidateString: NSAttributedString!) {
        // Pass a String (Sendable) into the main-actor closure, not the NSAttributedString.
        guard let candidate = candidateString?.string else { return }
        MainActor.assumeIsolated {
            guard !CandidatesPanel.shared.useCustomPanel else { return }
            recordSelection(of: candidate)
            selectedCandidateIndex = currentCandidates.firstIndex(of: candidate) ?? 0
        }
    }

    /// The candidate to commit in IMK panel mode, or nil if there is none.
    private var imkSelectedCandidate: String? {
        guard !currentCandidates.isEmpty else { return nil }
        let index = currentCandidates.indices.contains(selectedCandidateIndex) ? selectedCandidateIndex : 0
        return currentCandidates[index]
    }

    /// Remembers the user's choice for the current term in the weight cache.
    /// Shared by the IMK and custom-panel selection callbacks.
    private func recordSelection(of candidate: String) {
        guard UserDefaults.standard.bool(for: .includeDictionary), !termStr.isEmpty else { return }

        let isFirst = candidate == currentCandidates.first
        if isFirst && prevSelected == -1 { return }

        // Only candidates built as prefix + word + suffix can be stored. The
        // AutoCorrect emoticon for the whole buffer is not, and slicing it by
        // the prefix/suffix lengths gives a wrong or negative range.
        guard let word = Self.word(in: candidate, prefix: prefixStr, suffix: suffixStr) else { return }
        CacheManager.shared.setString(word, forKey: termStr)

        if let tmpArray = CacheManager.shared.base(forKey: candidate), tmpArray.count > 1 {
            CacheManager.shared.setString(tmpArray[1], forKey: tmpArray[0])
        }
    }

    /// Strips `prefix` and `suffix` from `candidate`; nil if the candidate
    /// is not `prefix + word + suffix` with a non-empty word.
    nonisolated static func word(in candidate: String, prefix: String, suffix: String) -> String? {
        let ns = candidate as NSString
        let prefLen = (prefix as NSString).length
        let sufLen = (suffix as NSString).length
        guard ns.length > prefLen + sufLen,
              candidate.hasPrefix(prefix),
              candidate.hasSuffix(suffix) else { return nil }
        return ns.substring(with: NSRange(location: prefLen, length: ns.length - prefLen - sufLen))
    }

    @objc nonisolated override func candidateSelected(_ candidateString: NSAttributedString!) {
        guard let candidate = candidateString?.string else { return }
        MainActor.assumeIsolated {
            guard !CandidatesPanel.shared.useCustomPanel else { return }
            currentClient?.insertText(candidate, replacementRange: NSRange(location: NSNotFound, length: 0))

            clearCompositionBuffer()
            currentCandidates.removeAll()
            updateCandidatesPanel()

            usedArrowKeys = false
            if UserDefaults.standard.bool(for: .includeDictionary) {
                CacheManager.shared.persist()
            }
        }
    }

    // MARK: - Candidate Actions

    private func commitCandidate(_ candidate: String) {
        currentClient?.insertText(candidate, replacementRange: NSRange(location: NSNotFound, length: 0))

        clearCompositionBuffer()
        currentCandidates.removeAll()
        updateCandidatesPanel()

        usedArrowKeys = false
        if UserDefaults.standard.bool(for: .includeDictionary) {
            CacheManager.shared.persist()
        }
    }

    @objc nonisolated override func commitComposition(_ sender: Any!) {
        nonisolated(unsafe) let client = sender as? IMKTextInput
        MainActor.assumeIsolated {
            guard !composedBuffer.isEmpty else { return }

            client?.insertText(composedBuffer, replacementRange: NSRange(location: NSNotFound, length: 0))

            clearCompositionBuffer()
            currentCandidates.removeAll()
            updateCandidatesPanel()
        }
    }

    @objc nonisolated override func composedString(_ sender: Any!) -> Any! {
        let buffer = MainActor.assumeIsolated { composedBuffer }
        return NSAttributedString(string: buffer)
    }

    private func clearCompositionBuffer() {
        composedBuffer = ""
        currentClient?.setMarkedText(
            "",
            selectionRange: NSRange(location: 0, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: NSNotFound)
        )
    }

    // MARK: - Input Handling

    @objc nonisolated override func inputText(_ string: String!, client sender: Any!) -> Bool {
        self.currentClient = sender as? (any IMKTextInput)
        return MainActor.assumeIsolated { () -> Bool in

            if string == " " {
                if CandidatesPanel.shared.useCustomPanel {
                    if let candidate = CandidatesPanel.shared.selectedCandidate {
                        commitCandidate(candidate)
                    }
                } else if let candidate = imkSelectedCandidate {
                    candidateSelected(NSAttributedString(string: candidate))
                }
                return false
            }

            // Number key selection (1-9) when custom panel is visible
            if CandidatesPanel.shared.useCustomPanel,
               CandidatesPanel.shared.isVisible,
               let digit = string.first, digit >= "1", digit <= "9" {
                let index = Int(String(digit))! - 1
                if index < currentCandidates.count {
                    commitCandidate(currentCandidates[index])
                    return true
                }
            }

            composedBuffer += string
            findCurrentCandidates()
            updateComposition()
            updateCandidatesPanel()
            return true
        }
    }

    @objc func deleteBackward(_ sender: Any?) {
        guard !composedBuffer.isEmpty else { return }
        composedBuffer.removeLast()
        findCurrentCandidates()
        updateComposition()
        updateCandidatesPanel()
    }

    @objc func insertTab(_ sender: Any?) {
        commitText("\t")
    }

    @objc func insertNewline(_ sender: Any?) {
        if UserDefaults.standard.bool(for: .commitNewLineOnEnter) {
            commitText("\n")
        } else {
            commitText("")
        }
    }

    @objc func moveUp(_ sender: Any?) {
        if CandidatesPanel.shared.isVisible {
            usedArrowKeys = true
            CandidatesPanel.shared.moveUp(self)
        }
    }

    @objc func moveDown(_ sender: Any?) {
        if CandidatesPanel.shared.isVisible {
            usedArrowKeys = true
            CandidatesPanel.shared.moveDown(self)
        }
    }

    @objc func moveLeft(_ sender: Any?) {
        if CandidatesPanel.shared.isVisible {
            usedArrowKeys = true
            CandidatesPanel.shared.moveLeft(self)
        }
    }

    @objc func moveRight(_ sender: Any?) {
        if CandidatesPanel.shared.isVisible {
            usedArrowKeys = true
            CandidatesPanel.shared.moveRight(self)
        }
    }

    @objc func cancelOperation(_ sender: Any?) {
        clearCompositionBuffer()
        currentCandidates.removeAll()
        CandidatesPanel.shared.hide()
    }

    @objc nonisolated override func didCommand(by aSelector: Selector, client sender: Any!) -> Bool {
        self.currentClient = sender as? (any IMKTextInput)
        nonisolated(unsafe) let sender = sender
        return MainActor.assumeIsolated { () -> Bool in
            guard !composedBuffer.isEmpty else { return false }

            // Escape: cancel composition (both modes)
            if aSelector == #selector(cancelOperation(_:)) {
                cancelOperation(sender)
                return true
            }

            // All navigable commands
            if responds(to: aSelector) {
                if aSelector == #selector(insertTab(_:)) ||
                   aSelector == #selector(insertNewline(_:)) ||
                   aSelector == #selector(deleteBackward(_:)) ||
                   aSelector == #selector(moveLeft(_:)) ||
                   aSelector == #selector(moveRight(_:)) ||
                   aSelector == #selector(moveUp(_:)) ||
                   aSelector == #selector(moveDown(_:)) {
                    perform(aSelector, with: sender)
                    return true
                }
            }
            return false
        }
    }

    private func commitText(_ string: String) {
        if CandidatesPanel.shared.useCustomPanel {
            if let candidate = CandidatesPanel.shared.selectedCandidate {
                commitCandidate(candidate)
                if !string.isEmpty {
                    currentClient?.insertText(string, replacementRange: NSRange(location: NSNotFound, length: 0))
                }
            } else {
                NSSound.beep()
            }
        } else {
            if let candidate = imkSelectedCandidate {
                candidateSelected(NSAttributedString(string: candidate))
                currentClient?.insertText(string, replacementRange: NSRange(location: NSNotFound, length: 0))
            } else {
                NSSound.beep()
            }
        }
    }

    @objc nonisolated override func menu() -> NSMenu! {
        // NSMenu is not Sendable, so it can't be returned out of assumeIsolated.
        nonisolated(unsafe) var appMenu: NSMenu?
        MainActor.assumeIsolated {
            appMenu = (NSApp.delegate as? AppDelegate)?.menu
        }
        return appMenu
    }

    @objc nonisolated override func showPreferences(_ sender: Any?) {
        MainActor.assumeIsolated {
            guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
            appDelegate.imPref?.showPreferencesWindow()
        }
    }
}

// MARK: - CandidatePanelDelegate

extension AvroKeyboardController: CandidatePanelDelegate {
    func candidateSelectionChanged(to candidate: String, at index: Int) {
        recordSelection(of: candidate)
        selectedCandidateIndex = index
    }

    func candidateSelected(_ candidate: String, at index: Int) {
        commitCandidate(candidate)
    }
}

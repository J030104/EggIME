/// Pure transition decision plus the shared, ordered application of its effects.
/// A mode callback does not establish a host-field change: remote client proxy
/// identity may vary even when macOS is only resynchronizing the same mode.
struct InputModeTransition: Equatable {
    let changesMode: Bool
    let changesClient: Bool

    init(currentPlainMode: Bool, requestedPlainMode: Bool, currentClient: AnyObject?, incomingClient: AnyObject?) {
        changesMode = currentPlainMode != requestedPlainMode
        changesClient = incomingClient != nil && incomingClient !== currentClient
    }

    /// Only a real mode change may apply effects. A same-mode callback must not
    /// finish composition, even if its sender is nil or a different proxy object.
    /// Real host activation is handled separately by activateServer.
    @discardableResult
    func apply(commitOldClient: () -> Void, assignIncomingClient: () -> Void,
               assignMode: () -> Void, overrideKeyboard: () -> Void) -> Bool {
        guard changesMode else { return false }
        commitOldClient()
        if changesClient { assignIncomingClient() }
        assignMode()
        overrideKeyboard()
        return true
    }
}

enum AuthorityMode { auto, guided, handsOffWatch, pausedByUser }

class SafetyDecision {
  final bool allowed;
  final bool requiresApproval;
  final String reason;
  const SafetyDecision(this.allowed, this.requiresApproval, this.reason);
}

class SafetyGate {
  AuthorityMode mode = AuthorityMode.auto;
  int maxSteps = 40;
  int maxScrollsPerScreen = 6;
  int _scrollsOnCurrentScreen = 0;
  String _lastScreenHash = '';

  static const List<String> _riskyKeywords = [
    'delete', 'remove', 'pay', 'purchase', 'buy', 'send', 'post', 'publish',
    'submit', 'transfer', 'logout', 'revoke', 'force push', 'rm -rf', 'reset --hard',
  ];

  void onScreenObserved(String screenHash) {
    if (screenHash != _lastScreenHash) {
      _lastScreenHash = screenHash;
      _scrollsOnCurrentScreen = 0;
    }
  }

  SafetyDecision checkAction({
    required int step,
    required String action,
    required String text,
    required String packageName,
  }) {
    if (mode == AuthorityMode.pausedByUser) {
      return const SafetyDecision(false, true, 'PAUSED_BY_USER: Finger takeover active');
    }
    if (mode == AuthorityMode.handsOffWatch) {
      if (action == 'wait' || action == 'done') {
        return const SafetyDecision(true, false, 'WATCH_OK');
      }
      return const SafetyDecision(false, false, 'HANDS_OFF_WATCH: Execution blocked');
    }
    if (step > maxSteps) {
      return SafetyDecision(false, true, 'STEP_BUDGET_REACHED ($maxSteps)');
    }
    if (action == 'swipe') {
      _scrollsOnCurrentScreen++;
      if (_scrollsOnCurrentScreen > maxScrollsPerScreen) {
        return SafetyDecision(false, true, 'SCROLL_BUDGET_REACHED ($maxScrollsPerScreen)');
      }
    }

    final hay = '${action.toLowerCase()} ${text.toLowerCase()}';
    final isRisky = _riskyKeywords.any((k) => hay.contains(k));
    if (isRisky && mode == AuthorityMode.guided) {
      return SafetyDecision(false, true, 'GUIDED_APPROVAL_REQUIRED on $packageName');
    }
    return const SafetyDecision(true, false, 'OK');
  }
}

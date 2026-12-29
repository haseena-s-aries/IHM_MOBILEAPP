/// Approved recommendation for a checkpoint: required action, numbered
/// inspection / repair steps, priority and follow-up.
class CheckpointRecommendation {
  final int checkpointId;
  final String action;
  final List<String> steps;

  /// High | Medium | Low
  final String priority;
  final bool requiresFollowUp;
  final bool isAiAssisted;
  final String? approvedBy;
  final DateTime? approvedAt;

  /// The checkpoint remarks changed after approval (server check).
  final bool remarksChanged;

  /// Saved on this phone, not yet sent to the server.
  final bool pendingSync;

  // Only for saving: the AI draft as suggested and the model used.
  final String? model;
  final Map<String, dynamic>? aiDraft;
  final String? remarksAtApproval;

  static const priorities = ['High', 'Medium', 'Low'];

  const CheckpointRecommendation({
    required this.checkpointId,
    required this.action,
    this.steps = const [],
    this.priority = 'Medium',
    this.requiresFollowUp = false,
    this.isAiAssisted = false,
    this.approvedBy,
    this.approvedAt,
    this.remarksChanged = false,
    this.pendingSync = false,
    this.model,
    this.aiDraft,
    this.remarksAtApproval,
  });

  static String normalizePriority(String? value) {
    final v = (value ?? '').trim().toLowerCase();
    return priorities.firstWhere((p) => p.toLowerCase() == v, orElse: () => 'Medium');
  }

  static List<String> cleanSteps(Iterable<dynamic>? steps) => (steps ?? const [])
      .map((s) => s.toString().replaceFirst(RegExp(r'^\s*(\d+[.)]|[-•*])\s*'), '').trim())
      .where((s) => s.isNotEmpty)
      .toList();

  factory CheckpointRecommendation.fromJson(Map<String, dynamic> json, {int? checkpointId}) {
    dynamic v(String camel, String pascal) => json[camel] ?? json[pascal];
    final id = v('checkpointId', 'CheckpointId');
    final approvedAt = v('approvedAt', 'ApprovedAt');
    return CheckpointRecommendation(
      checkpointId: checkpointId ?? (id is int ? id : int.tryParse('$id') ?? 0),
      action: (v('action', 'Action') ?? '').toString().trim(),
      steps: cleanSteps(v('steps', 'Steps') as List?),
      priority: normalizePriority(v('priority', 'Priority')?.toString()),
      requiresFollowUp: v('requiresFollowUp', 'RequiresFollowUp') == true,
      isAiAssisted: v('isAiAssisted', 'IsAiAssisted') == true,
      approvedBy: v('approvedBy', 'ApprovedBy')?.toString(),
      approvedAt: approvedAt == null ? null : DateTime.tryParse(approvedAt.toString()),
      remarksChanged: v('remarksChanged', 'RemarksChanged') == true,
      pendingSync: json['pendingSync'] == true,
      model: v('model', 'Model')?.toString(),
      aiDraft: v('aiDraft', 'AiDraft') is Map ? Map<String, dynamic>.from(v('aiDraft', 'AiDraft') as Map) : null,
      remarksAtApproval: json['remarks']?.toString(),
    );
  }

  /// Body for PUT .../recommendation (also kept in the offline queue).
  Map<String, dynamic> toSaveJson() => {
        'action': action,
        'steps': steps,
        'priority': priority,
        'requiresFollowUp': requiresFollowUp,
        'isAiAssisted': isAiAssisted,
        'model': model,
        'aiDraft': aiDraft,
        'remarks': remarksAtApproval,
        'approvedAt': (approvedAt ?? DateTime.now()).toUtc().toIso8601String(),
      };

  /// Stored on the phone.
  Map<String, dynamic> toLocalJson() => {
        ...toSaveJson(),
        'checkpointId': checkpointId,
        'approvedBy': approvedBy,
        'remarksChanged': remarksChanged,
        'pendingSync': pendingSync,
      };

  CheckpointRecommendation copyWith({bool? pendingSync, String? approvedBy, bool? remarksChanged}) =>
      CheckpointRecommendation(
        checkpointId: checkpointId,
        action: action,
        steps: steps,
        priority: priority,
        requiresFollowUp: requiresFollowUp,
        isAiAssisted: isAiAssisted,
        approvedBy: approvedBy ?? this.approvedBy,
        approvedAt: approvedAt,
        remarksChanged: remarksChanged ?? this.remarksChanged,
        pendingSync: pendingSync ?? this.pendingSync,
        model: model,
        aiDraft: aiDraft,
        remarksAtApproval: remarksAtApproval,
      );
}

/// Result of "Suggest recommendation" (a draft, nothing saved).
class RecommendationSuggestion {
  final bool needed;
  final String message;
  final CheckpointRecommendation? draft;
  final String model;

  const RecommendationSuggestion({required this.needed, this.message = '', this.draft, this.model = ''});

  factory RecommendationSuggestion.fromJson(Map<String, dynamic> json, int checkpointId) {
    final d = json['draft'] ?? json['Draft'];
    final model = (json['model'] ?? json['Model'] ?? '').toString();
    final draft = d is Map
        ? CheckpointRecommendation.fromJson(Map<String, dynamic>.from(d), checkpointId: checkpointId)
        : null;
    return RecommendationSuggestion(
      needed: (json['needed'] ?? json['Needed']) == true,
      message: (json['message'] ?? json['Message'] ?? '').toString(),
      draft: draft == null || draft.action.isEmpty ? null : draft,
      model: model,
    );
  }
}

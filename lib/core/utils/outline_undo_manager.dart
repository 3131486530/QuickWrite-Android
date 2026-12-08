import 'package:flutter/material.dart';
import 'package:quick_write/core/models/outline_models.dart';
import 'package:quick_write/core/utils/text_style_range.dart';

/// 大纲编辑器完整状态快照
///
/// 捕获某一时刻大纲编辑器的所有状态，用于撤销/恢复。
/// 包含树结构、焦点、选区等全部 UI 状态，确保撤销后能完整恢复。
class OutlineTreeSnapshot {
  /// 根节点列表的深拷贝
  final List<OutlineNode> roots;

  /// 当前焦点所在节点的 ID
  final String? focusedNodeId;

  /// 焦点节点的文本选区
  final TextSelection? focusedSelection;

  /// 多节点选中的节点 ID 集合
  final Set<String> selectedNodeIds;

  /// 全选级别（0=未全选，1=主题，2=文档）
  final int selectAllLevel;

  /// 选区锚点索引（Shift+click 扩展选区时的起始点）
  final int? selectionAnchorIndex;

  /// 正在编辑备注的节点 ID（null 表示没有备注输入框处于编辑状态）
  ///
  /// 撤销/恢复据此把视口、焦点和光标交还给当时正在编辑的备注区。
  final String? noteEditingNodeId;

  /// 大纲标题文本（章节标题输入框的内容）
  ///
  /// 标题输入框不属于节点文本控制器，需要单独纳入快照，
  /// 否则标题编辑不进撤销栈，撤销/恢复对标题无效。
  final String? titleText;

  /// 大纲标题的文本选区（标题编辑时才有值）
  final TextSelection? titleSelection;

  OutlineTreeSnapshot({
    required this.roots,
    this.focusedNodeId,
    this.focusedSelection,
    required this.selectedNodeIds,
    required this.selectAllLevel,
    this.selectionAnchorIndex,
    this.noteEditingNodeId,
    this.titleText,
    this.titleSelection,
  });

  /// 创建一份修改了标题字段的副本
  OutlineTreeSnapshot copyWithTitle({
    String? titleText,
    TextSelection? titleSelection,
    bool clearTitleSelection = false,
  }) {
    return OutlineTreeSnapshot(
      roots: roots,
      focusedNodeId: focusedNodeId,
      focusedSelection: focusedSelection,
      selectedNodeIds: selectedNodeIds,
      selectAllLevel: selectAllLevel,
      selectionAnchorIndex: selectionAnchorIndex,
      noteEditingNodeId: noteEditingNodeId,
      titleText: titleText ?? this.titleText,
      titleSelection: clearTitleSelection
          ? null
          : (titleSelection ?? this.titleSelection),
    );
  }
}

/// 撤销/恢复操作
///
/// 纯快照模式：每个操作只记录前后两个快照。
/// - 撤销 = 应用 before 快照
/// - 重做 = 应用 after 快照
///
/// 文本编辑的合并通过比较前后快照的文本来判断，
/// 合并时更新 after 快照，before 快照保持不变。
class OutlineUndoAction {
  /// 操作前的快照
  final OutlineTreeSnapshot before;

  /// 操作后的快照
  OutlineTreeSnapshot after;

  /// 操作描述（可用于 UI 显示）
  final String description;

  /// 操作时间戳（用于文本编辑合并判断）
  DateTime timestamp;

  /// 被编辑的节点 ID（仅文本编辑合并判断时使用，结构操作为 null）
  final String? editedNodeId;

  /// 被编辑备注的节点 ID（仅备注编辑合并判断时使用，其余操作为 null）
  final String? editedNoteNodeId;

  /// 是否为大纲标题编辑（标题编辑合并判断时使用）
  final bool editedTitle;

  OutlineUndoAction({
    required this.before,
    required this.after,
    required this.description,
    required this.timestamp,
    this.editedNodeId,
    this.editedNoteNodeId,
    this.editedTitle = false,
  });
}

/// 撤销/重做时的文本改动区间
///
/// 记录本次操作影响的正文节点，以及恢复后文本中真正变化的区间，
/// 供编辑器把光标/选区落到改动处，让用户一眼看出「从哪里到哪里」。
class OutlineUndoChange {
  /// 发生改动的正文节点 ID；为 null 表示改动落在不属节点的大纲标题输入框
  final String? nodeId;

  /// 恢复后的节点文本（撤销为 before 文本，重做为 after 文本）
  final String text;

  /// 改动区间起点（含）
  final int start;

  /// 改动区间终点（不含）；等于 [start] 表示纯删除
  final int end;

  const OutlineUndoChange({
    this.nodeId,
    required this.text,
    required this.start,
    required this.end,
  });

  /// 改动是否落在大纲标题上
  bool get isTitle => nodeId == null;
}

/// 文本改动区间（相对恢复后文本的起始与结束偏移）
class _TextChangeRange {
  final int start;
  final int end;

  const _TextChangeRange(this.start, this.end);
}

/// 大纲编辑器撤销/恢复管理器
///
/// 全局管理整个大纲编辑器的撤销/恢复栈，采用纯快照模式。
class OutlineUndoManager {
  /// 最大撤销层级
  final int maxLevels;

  /// 撤销栈
  final List<OutlineUndoAction> _undoStack = [];

  /// 重做栈
  final List<OutlineUndoAction> _redoStack = [];

  /// 是否正在执行撤销/重做
  ///
  /// 此标志为 true 时，控制器变化监听器不做任何处理，
  /// 由 [undo]/[redo] 方法在执行完毕后统一刷新 [_lastValues]。
  bool _isUndoRedoing = false;

  /// 是否正在批量操作中（结构操作期间）
  ///
  /// 此标志为 true 时，控制器变化监听器直接返回，
  /// 文本变化由结构操作的快照统一捕获。
  bool _isBatching = false;

  /// 批量操作开始前的快照
  OutlineTreeSnapshot? _batchBefore;

  /// 节点 ID 到控制器的映射（用于刷新最后值和注销）
  final Map<String, TextEditingController> _trackedControllers = {};

  /// 节点 ID 到监听器闭包的映射（用于注销时移除监听）
  final Map<String, VoidCallback> _listeners = {};

  /// 节点 ID 到上次文本值的映射（用于检测变化和合并判断）
  final Map<String, TextEditingValue> _lastValues = {};

  /// 捕获快照的回调（由编辑器状态提供）
  ///
  /// 可选参数 [focusNodeId] / [focusSelection] 用于在异步聚焦场景下
  /// 显式指定快照的焦点状态，避免 hasFocus 未及时生效导致快照记录错误焦点。
  ///
  /// 可选参数 [nodeTextOverrides] 用于文本编辑场景：
  /// 由于控制器变化监听器触发时，节点的 text 字段尚未通过 onChanged 同步，
  /// 直接深拷贝会捕获到旧文本。传入 {nodeId: text} 覆盖可确保 before/after 快照
  /// 分别记录编辑前和编辑后的正确文本。
  ///
  /// 可选参数 [nodeCaretOffsets] 与 [nodeTextOverrides] 配合使用：
  /// 传入 {nodeId: caretOffset} 表示文本覆盖后光标所在的偏移量，
  /// 供快照同步调整样式区间时精确定位被删除的区间。
  final OutlineTreeSnapshot Function({
    String? focusNodeId,
    TextSelection? focusSelection,
    Map<String, String>? nodeTextOverrides,
    Map<String, int>? nodeCaretOffsets,
  })
  _captureSnapshot;

  /// 应用快照的回调（由编辑器状态提供）
  ///
  /// [change] 为本次撤销/重做的文本改动区间；正文与标题编辑都会带上，
  /// 标题以 nodeId 为空（[OutlineUndoChange.isTitle]）标识，结构操作与备注编辑为 null。
  final void Function(
    OutlineTreeSnapshot snapshot, {
    OutlineUndoChange? change,
    bool restoreTitle,
  })
  _applySnapshot;

  OutlineUndoManager({
    required OutlineTreeSnapshot Function({
      String? focusNodeId,
      TextSelection? focusSelection,
      Map<String, String>? nodeTextOverrides,
      Map<String, int>? nodeCaretOffsets,
    })
    captureSnapshot,
    required void Function(
      OutlineTreeSnapshot snapshot, {
      OutlineUndoChange? change,
      bool restoreTitle,
    })
    applySnapshot,
    this.maxLevels = 100,
  }) : _captureSnapshot = captureSnapshot,
       _applySnapshot = applySnapshot;

  /// 是否可以撤销
  bool get canUndo => _undoStack.isNotEmpty;

  /// 是否可以重做
  bool get canRedo => _redoStack.isNotEmpty;

  /// 收集撤销栈与重做栈中所有快照仍引用的图片文件名
  ///
  /// 撤销与重做都是整棵恢复快照中的树，快照里的图片引用会随恢复重新生效。
  /// 清理不再被当前树引用的图片时必须避开这些文件名，否则用户先撤销、
  /// 再重做就会得到「有引用、无文件」的裂图。
  Set<String> referencedImageFileNames() {
    final referenced = <String>{};

    void walk(OutlineNode node) {
      if (node.imageFileName.isNotEmpty) referenced.add(node.imageFileName);
      for (final child in node.children) {
        walk(child);
      }
    }

    void scan(OutlineTreeSnapshot snapshot) {
      for (final root in snapshot.roots) {
        walk(root);
      }
    }

    for (final action in _undoStack) {
      scan(action.before);
      scan(action.after);
    }
    for (final action in _redoStack) {
      scan(action.before);
      scan(action.after);
    }
    return referenced;
  }

  /// 是否正在批量操作中
  bool get isBatching => _isBatching;

  /// 注册控制器到管理器
  ///
  /// 注册后，管理器会监听该控制器的文本变化并自动记录撤销项。
  /// 重复注册同一节点 ID 会被忽略。
  void registerController(String nodeId, TextEditingController controller) {
    if (_trackedControllers.containsKey(nodeId)) return;
    _trackedControllers[nodeId] = controller;
    _lastValues[nodeId] = controller.value;

    void listener() => _onControllerChanged(nodeId, controller);
    _listeners[nodeId] = listener;
    controller.addListener(listener);
  }

  /// 注销控制器
  ///
  /// 在节点被删除时调用，移除监听器并清理追踪状态。
  void unregisterController(String nodeId, TextEditingController controller) {
    final listener = _listeners.remove(nodeId);
    if (listener != null) {
      controller.removeListener(listener);
    }
    _trackedControllers.remove(nodeId);
    _lastValues.remove(nodeId);
  }

  /// 清空所有历史记录
  ///
  /// 在加载新文档或重置编辑器时调用。
  void clearHistory() {
    _undoStack.clear();
    _redoStack.clear();
  }

  /// 开始批量操作
  ///
  /// 在结构操作（增删节点、移动节点等）开始前调用，
  /// 捕获操作前的快照并抑制文本变化监听。
  /// 必须与 [endBatch] 配对使用。
  void beginBatch() {
    if (_isBatching) return;
    _isBatching = true;
    _batchBefore = _captureSnapshot();
  }

  /// 结束批量操作并记录
  ///
  /// 在结构操作完成后调用，捕获操作后的快照，
  /// 将前后快照作为一条撤销记录推入撤销栈。
  ///
  /// [focusNodeId] / [focusSelection] 用于异步聚焦场景：
  /// 当 endBatch 调用时焦点可能尚未通过 hasFocus 生效，
  /// 此时显式传入期望的焦点节点和选区，保证快照记录正确的焦点状态。
  void endBatch({
    required String description,
    String? focusNodeId,
    TextSelection? focusSelection,
  }) {
    if (!_isBatching) return;
    final before = _batchBefore;
    _batchBefore = null;
    _isBatching = false;

    if (before == null) return;

    final after = _captureSnapshot(
      focusNodeId: focusNodeId,
      focusSelection: focusSelection,
    );
    _undoStack.add(
      OutlineUndoAction(
        before: before,
        after: after,
        description: description,
        timestamp: DateTime.now(),
      ),
    );
    _redoStack.clear();
    if (_undoStack.length > maxLevels) {
      _undoStack.removeAt(0);
    }

    // 刷新所有控制器的最后值，确保后续文本编辑的 before 状态正确
    _refreshLastValues();
  }

  /// 在快照树上原地改写某个节点的文本与样式区间
  ///
  /// 快照的 roots 是该动作独占的深拷贝，合并连续输入时直接改写可避免
  /// 每帧重建整树；样式区间按文本差异平移，与重建快照的结果保持一致。
  void _updateSnapshotNodeText(
    OutlineTreeSnapshot snapshot,
    String nodeId,
    String text,
    int? caretOffset,
  ) {
    OutlineNode? target;
    void visit(OutlineNode node) {
      if (target != null) return;
      if (node.id == nodeId) {
        target = node;
        return;
      }
      for (final child in node.children) {
        visit(child);
        if (target != null) return;
      }
    }

    for (final root in snapshot.roots) {
      visit(root);
      if (target != null) break;
    }

    final node = target;
    if (node == null || node.text == text) return;
    node.styleRanges = TextStyleRangeUtils.adjustForTextChange(
      node.styleRanges,
      node.text,
      text,
      caretOffset: caretOffset,
    );
    node.text = text;
  }

  /// 在快照树上原地改写某个节点的备注文本
  ///
  /// 备注文本不在快照的正文/样式区间内，必须独立改写：若复用
  /// [_updateSnapshotNodeText]，会把备注文本写进节点正文，撤销/重做该动作时
  /// 正文被备注覆盖，并随自动保存落盘。
  void _updateSnapshotNodeNote(
    OutlineTreeSnapshot snapshot,
    String nodeId,
    String note,
  ) {
    OutlineNode? target;
    void visit(OutlineNode node) {
      if (target != null) return;
      if (node.id == nodeId) {
        target = node;
        return;
      }
      for (final child in node.children) {
        visit(child);
        if (target != null) return;
      }
    }

    for (final root in snapshot.roots) {
      visit(root);
      if (target != null) break;
    }

    final node = target;
    if (node == null || node.note == note) return;
    node.note = note;
  }

  /// 记录一次备注编辑（惰性快照版）
  ///
  /// 与 [recordNoteEdit] 语义一致，但快照由回调按需创建：
  /// 命中 1 秒合并窗口时不会捕获任何快照，仅原地更新 after，
  /// 避免备注连续输入时为每个字符深拷贝整棵树。
  ///
  /// [apply] 在 before 快照捕获之后、after 快照捕获之前执行，
  /// 用于真正写入备注文本，确保前后快照分别对应修改前/后的状态。
  void recordNoteEditValue({
    required String nodeId,
    required String note,
    required OutlineTreeSnapshot Function() captureSnapshot,
    required void Function() apply,
  }) {
    final now = DateTime.now();
    final lastAction = _undoStack.isEmpty ? null : _undoStack.last;
    if (lastAction != null &&
        lastAction.editedNoteNodeId == nodeId &&
        now.difference(lastAction.timestamp).inMilliseconds < 1000) {
      apply();
      // 备注文本独立于正文，合并时只改写 after 快照里的备注字段
      _updateSnapshotNodeNote(lastAction.after, nodeId, note);
      lastAction.timestamp = now;
      _redoStack.clear();
      return;
    }

    final before = captureSnapshot();
    apply();
    final after = captureSnapshot();
    _undoStack.add(
      OutlineUndoAction(
        before: before,
        after: after,
        description: '编辑备注',
        timestamp: now,
        editedNoteNodeId: nodeId,
      ),
    );
    if (_undoStack.length > maxLevels) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }

  /// 记录一次大纲标题编辑（惰性快照版）
  ///
  /// 命中 1 秒合并窗口时只做一次 O(1) 的标题字段替换，
  /// 不重建整树快照；未命中时才捕获一次当前快照并派生 before。
  void recordTitleEditValue({
    required String titleText,
    required TextSelection? titleSelection,
    required String previousTitle,
    required OutlineTreeSnapshot Function() captureSnapshot,
  }) {
    final now = DateTime.now();
    final lastAction = _undoStack.isEmpty ? null : _undoStack.last;
    if (lastAction != null &&
        lastAction.editedTitle &&
        now.difference(lastAction.timestamp).inMilliseconds < 1000) {
      lastAction.after = lastAction.after.copyWithTitle(
        titleText: titleText,
        titleSelection: titleSelection,
      );
      lastAction.timestamp = now;
      _redoStack.clear();
      return;
    }

    final after = captureSnapshot();
    final before = after.copyWithTitle(
      titleText: previousTitle,
      titleSelection: TextSelection.collapsed(offset: previousTitle.length),
    );
    _undoStack.add(
      OutlineUndoAction(
        before: before,
        after: after,
        description: '编辑标题',
        timestamp: now,
        editedTitle: true,
      ),
    );
    if (_undoStack.length > maxLevels) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }

  /// 记录一次备注编辑
  ///
  /// 备注输入框不属于节点文本控制器，由编辑器在内容变化回调中
  /// 分别捕获修改前后的快照后交给此方法；同一节点 1 秒内的连续输入合并为一条记录。
  void recordNoteEdit({
    required String nodeId,
    required OutlineTreeSnapshot before,
    required OutlineTreeSnapshot after,
  }) {
    final now = DateTime.now();
    final lastAction = _undoStack.isEmpty ? null : _undoStack.last;
    if (lastAction != null &&
        lastAction.editedNoteNodeId == nodeId &&
        now.difference(lastAction.timestamp).inMilliseconds < 1000) {
      // 连续输入合并：before 保持不变，after 更新为当前状态
      lastAction.after = after;
      lastAction.timestamp = now;
    } else {
      _undoStack.add(
        OutlineUndoAction(
          before: before,
          after: after,
          description: '编辑备注',
          timestamp: now,
          editedNoteNodeId: nodeId,
        ),
      );
      if (_undoStack.length > maxLevels) {
        _undoStack.removeAt(0);
      }
    }
    _redoStack.clear();
  }

  /// 记录一次大纲标题编辑
  ///
  /// 标题输入框同样不属于节点文本控制器，由编辑器在标题文本变化时
  /// 捕获修改前后的快照后交给此方法；1 秒内的连续输入合并为一条记录。
  void recordTitleEdit({
    required OutlineTreeSnapshot before,
    required OutlineTreeSnapshot after,
  }) {
    final now = DateTime.now();
    final lastAction = _undoStack.isEmpty ? null : _undoStack.last;
    if (lastAction != null &&
        lastAction.editedTitle &&
        now.difference(lastAction.timestamp).inMilliseconds < 1000) {
      // 连续输入合并：before 保持不变，after 更新为当前状态
      lastAction.after = after;
      lastAction.timestamp = now;
    } else {
      _undoStack.add(
        OutlineUndoAction(
          before: before,
          after: after,
          description: '编辑标题',
          timestamp: now,
          editedTitle: true,
        ),
      );
      if (_undoStack.length > maxLevels) {
        _undoStack.removeAt(0);
      }
    }
    _redoStack.clear();
  }

  /// 撤销
  ///
  /// 返回值：true 表示成功执行了撤销；false 表示撤销栈为空
  bool undo() {
    if (_undoStack.isEmpty) return false;

    _isUndoRedoing = true;
    final action = _undoStack.removeLast();
    try {
      // 撤销 = 应用 before 快照，并把改动区间交给编辑器定位光标
      // 只有标题编辑动作才回写标题：整树快照里也存着标题，若正文/结构动作
      // 一并回写，会把标题退回该动作发生前的旧值并抢走焦点
      _applySnapshot(
        action.before,
        change: _changeOf(action, undo: true),
        restoreTitle: action.editedTitle,
      );
      _refreshLastValues();
    } catch (_) {
      // 应用快照失败时动作退回撤销栈：否则该动作既没生效、又已从撤销栈消失，
      // 撤销栈与文档就此失步，而它却躺在重做栈里等待被重做
      _undoStack.add(action);
      rethrow;
    } finally {
      // 必须复位：一旦卡在 true，后续所有文本输入都不再进撤销栈，
      // 撤销/重做对整篇文档永久失效，直到重开编辑器
      _isUndoRedoing = false;
    }
    // 快照已成功落地，再把动作移入重做栈
    _redoStack.add(action);
    return true;
  }

  /// 重做
  ///
  /// 返回值：true 表示成功执行了重做；false 表示重做栈为空
  bool redo() {
    if (_redoStack.isEmpty) return false;

    _isUndoRedoing = true;
    final action = _redoStack.removeLast();
    try {
      // 重做 = 应用 after 快照
      // 修正光标位置：中文输入法 composing 结束时光标可能停在新增文字前面，这里将其推到新增文字末尾
      final correctedAfter = _correctRedoCursorPosition(
        action.before,
        action.after,
      );
      _applySnapshot(
        correctedAfter,
        change: _changeOf(action, undo: false),
        restoreTitle: action.editedTitle,
      );
      _refreshLastValues();
    } catch (_) {
      // 同撤销：应用失败时把动作退回重做栈，避免重做栈与文档失步
      _redoStack.add(action);
      rethrow;
    } finally {
      _isUndoRedoing = false;
    }
    // 快照已成功落地，再把动作移入撤销栈
    _undoStack.add(action);
    return true;
  }

  /// 计算本次撤销/重做的文本改动区间
  ///
  /// 仅正文文本编辑动作带 [OutlineUndoAction.editedNodeId]；备注与标题各有
  /// 独立的落点逻辑，结构操作则沿用快照中的焦点节点。
  OutlineUndoChange? _changeOf(OutlineUndoAction action, {required bool undo}) {
    // 标题编辑：改写的是不属节点的标题输入框，落点以 nodeId 为空标识，
    // 由编辑器走标题分支把光标交还标题；before 快照记录的标题选区只是
    // 编辑前的末尾位置，不能直接用来定位，必须按文本差异重算区间
    if (action.editedTitle) {
      final String? beforeTitle = action.before.titleText;
      final String? afterTitle = action.after.titleText;
      if (beforeTitle != null &&
          afterTitle != null &&
          beforeTitle != afterTitle) {
        final String target = undo ? beforeTitle : afterTitle;
        final String other = undo ? afterTitle : beforeTitle;
        final _TextChangeRange range = _diffRange(target, other);
        return OutlineUndoChange(
          text: target,
          start: range.start,
          end: range.end,
        );
      }
    }

    final String? nodeId = action.editedNodeId;
    if (nodeId == null) return null;

    final String beforeText = _getNodeText(action.before, nodeId);
    final String afterText = _getNodeText(action.after, nodeId);
    if (beforeText == afterText) return null;

    final String target = undo ? beforeText : afterText;
    final String other = undo ? afterText : beforeText;
    final _TextChangeRange range = _diffRange(target, other);
    return OutlineUndoChange(
      nodeId: nodeId,
      text: target,
      start: range.start,
      end: range.end,
    );
  }

  /// 计算 [target] 相对 [other] 的变化区间
  ///
  /// 去掉公共前后缀后剩下的部分即本次真正变化的位置；
  /// 纯删除时区间退化为折叠光标，落在删除点上。
  _TextChangeRange _diffRange(String target, String other) {
    final int minLength = target.length < other.length
        ? target.length
        : other.length;

    int prefixLength = 0;
    while (prefixLength < minLength &&
        target[prefixLength] == other[prefixLength]) {
      prefixLength++;
    }
    int suffixLength = 0;
    while (suffixLength < minLength - prefixLength &&
        target[target.length - 1 - suffixLength] ==
            other[other.length - 1 - suffixLength]) {
      suffixLength++;
    }

    final int end = target.length - suffixLength;
    return _TextChangeRange(
      prefixLength,
      end < prefixLength ? prefixLength : end,
    );
  }

  /// 修正重做时的光标位置
  ///
  /// 中文输入法在 composing（候选框输入）结束时，光标可能停在新增文字的前面或中间，
  /// 导致 after 快照记录的选区位于新增文字起点而非终点。
  /// 此方法比较 before/after 快照中焦点节点的文本差异，若光标落后于新增文字末尾，
  /// 强制将其推到差异段末尾。逻辑与 [EditorUndoManager._calculateRedoCursorPosition] 一致。
  ///
  /// 仅对折叠选区进行修正，多选区状态保持原样以完整恢复选中范围。
  OutlineTreeSnapshot _correctRedoCursorPosition(
    OutlineTreeSnapshot before,
    OutlineTreeSnapshot after,
  ) {
    final focusedId = after.focusedNodeId;
    final selection = after.focusedSelection;
    // 无焦点节点或选区无效时不修正
    if (focusedId == null || selection == null || !selection.isValid) {
      return after;
    }
    // 非折叠选区保持原样（多选区状态需要完整恢复选中范围）
    if (!selection.isCollapsed) {
      return after;
    }

    final beforeText = _getNodeText(before, focusedId);
    final afterText = _getNodeText(after, focusedId);

    // 找到 before 和 after 文本的公共前缀长度
    int commonPrefixLength = 0;
    final int minLength = beforeText.length < afterText.length
        ? beforeText.length
        : afterText.length;
    while (commonPrefixLength < minLength &&
        beforeText[commonPrefixLength] == afterText[commonPrefixLength]) {
      commonPrefixLength++;
    }

    // 文本完全相同，无需修正
    if (afterText.length == beforeText.length && beforeText == afterText) {
      return after;
    }

    // 计算公共后缀长度，确定差异段的结束位置
    int commonSuffixLength = 0;
    final int maxSuffix = minLength - commonPrefixLength;
    while (commonSuffixLength < maxSuffix &&
        beforeText[beforeText.length - 1 - commonSuffixLength] ==
            afterText[afterText.length - 1 - commonSuffixLength]) {
      commonSuffixLength++;
    }

    final int changeEndIndex = afterText.length - commonSuffixLength;
    final String insertedText = afterText.substring(
      commonPrefixLength,
      changeEndIndex,
    );

    // 纯删除操作（没有新增文本），不修正光标
    if (insertedText.isEmpty) {
      return after;
    }

    // 纯空白字符插入（回车、空格等），保持系统原本的光标逻辑
    final bool isPureWhitespaceInsert =
        insertedText.trim().isEmpty &&
        afterText.length == beforeText.length + insertedText.length;
    if (isPureWhitespaceInsert) {
      return after;
    }

    // 光标落后于新增文字末尾时，将其推到末尾
    if (selection.baseOffset < changeEndIndex) {
      return OutlineTreeSnapshot(
        roots: after.roots,
        focusedNodeId: after.focusedNodeId,
        focusedSelection: TextSelection.collapsed(offset: changeEndIndex),
        selectedNodeIds: after.selectedNodeIds,
        selectAllLevel: after.selectAllLevel,
        selectionAnchorIndex: after.selectionAnchorIndex,
        noteEditingNodeId: after.noteEditingNodeId,
      );
    }

    return after;
  }

  /// 刷新所有控制器的最后值
  ///
  /// 在撤销/重做或批量操作结束后调用，
  /// 确保后续文本编辑的 before 状态与当前控制器值一致。
  void _refreshLastValues() {
    for (final entry in _trackedControllers.entries) {
      _lastValues[entry.key] = entry.value.value;
    }
  }

  /// 控制器变化监听器
  ///
  /// 自动检测文本变化并记录撤销项，支持连续输入合并。
  void _onControllerChanged(String nodeId, TextEditingController controller) {
    // 撤销/重做或批量操作期间，不做任何记录
    if (_isUndoRedoing || _isBatching) return;

    final currentValue = controller.value;
    final lastValue = _lastValues[nodeId];
    if (lastValue == null) {
      _lastValues[nodeId] = currentValue;
      return;
    }

    // 仅在文本真正变化时才记录（光标移动不产生新的撤销记录）
    if (currentValue.text != lastValue.text) {
      final now = DateTime.now();
      bool merged = false;

      // 尝试与上一次的编辑合并，以实现"连续输入只产生一次撤销"的效果
      if (_undoStack.isNotEmpty) {
        final lastAction = _undoStack.last;
        // 仅对同一节点的文本编辑进行合并
        if (lastAction.editedNodeId == nodeId) {
          final timeDiff = now.difference(lastAction.timestamp);

          // 合并条件：
          // 1. 两次编辑时间间隔小于 1 秒
          // 2. 光标没有被手动移动过（当前修改前的位置 == 上次修改后的位置）
          // 3. 修改前没有选中文本（即不是文本替换操作）
          if (timeDiff.inMilliseconds < 1000) {
            final lastAfterSelection = lastAction.after.focusedSelection;
            // 比较选区：上次编辑后的选区应与当前编辑前的选区一致
            if (lastAfterSelection != null &&
                lastValue.selection == lastAfterSelection &&
                lastValue.selection.isCollapsed) {
              // 只允许同向操作合并（同为连续输入，或同为连续删除）
              final lastBeforeText = _getNodeText(lastAction.before, nodeId);
              final lastAfterText = _getNodeText(lastAction.after, nodeId);
              final int lastDelta =
                  lastAfterText.length - lastBeforeText.length;
              final int currentDelta =
                  currentValue.text.length - lastValue.text.length;

              if ((lastDelta > 0 && currentDelta > 0) ||
                  (lastDelta < 0 && currentDelta < 0)) {
                // 满足条件，合并记录：更新 after 快照为当前状态
                // 传入 nodeTextOverrides 确保快照中的节点文本是当前控制器的文本，
                // 而不是尚未通过 onChanged 同步的旧 node.text
                // 合并路径：after 快照已由本动作独占，直接原地改写该节点文本，
                // 免去每次击键重建整树快照的开销（长文档输入的关键热路径）
                _updateSnapshotNodeText(
                  lastAction.after,
                  nodeId,
                  currentValue.text,
                  _caretOffsetsFor(nodeId, currentValue)[nodeId],
                );
                lastAction.timestamp = now;
                merged = true;
              }
            }
          }
        }
      }

      if (!merged) {
        // 新增一条撤销记录：before 为上次值对应的快照，after 为当前快照
        // 传入 nodeTextOverrides 确保快照中的节点文本与控制器的文本一致，
        // 而不是尚未通过 onChanged 同步的旧 node.text
        _undoStack.add(
          OutlineUndoAction(
            before: _captureSnapshot(
              focusNodeId: nodeId,
              focusSelection: lastValue.selection,
              nodeTextOverrides: {nodeId: lastValue.text},
            ),
            after: _captureSnapshot(
              focusNodeId: nodeId,
              focusSelection: currentValue.selection,
              nodeTextOverrides: {nodeId: currentValue.text},
              nodeCaretOffsets: _caretOffsetsFor(nodeId, currentValue),
            ),
            description: '编辑文本',
            timestamp: now,
            editedNodeId: nodeId,
          ),
        );
        if (_undoStack.length > maxLevels) {
          _undoStack.removeAt(0);
        }
      }

      // 一旦有新的修改，清空重做栈
      _redoStack.clear();
    }

    // 始终更新 _lastValue（包含了光标的移动），这样当下一次输入时，
    // before 状态就能准确记录输入前光标真正所在的位置
    _lastValues[nodeId] = currentValue;
  }

  /// 构造节点编辑后光标位置的覆盖表
  ///
  /// 仅折叠选区能确定光标的具体偏移，供快照按光标定位被删除的样式区间；
  /// 选区非折叠或无效时返回空表，由文本差异推断变化区间。
  Map<String, int> _caretOffsetsFor(String nodeId, TextEditingValue value) {
    final selection = value.selection;
    if (!selection.isValid || !selection.isCollapsed)
      return const <String, int>{};
    return {nodeId: selection.start};
  }

  /// 从快照中获取指定节点的文本
  ///
  /// 用于文本编辑合并时比较文本长度变化。
  String _getNodeText(OutlineTreeSnapshot snapshot, String nodeId) {
    OutlineNode? findNode(List<OutlineNode> nodes) {
      for (final node in nodes) {
        if (node.id == nodeId) return node;
        final found = findNode(node.children);
        if (found != null) return found;
      }
      return null;
    }

    final node = findNode(snapshot.roots);
    return node?.text ?? '';
  }

  /// 释放资源
  ///
  /// 移除所有控制器监听器并清空栈。
  void dispose() {
    for (final entry in _trackedControllers.entries) {
      final listener = _listeners[entry.key];
      if (listener != null) {
        entry.value.removeListener(listener);
      }
    }
    _trackedControllers.clear();
    _listeners.clear();
    _lastValues.clear();
    _undoStack.clear();
    _redoStack.clear();
  }
}

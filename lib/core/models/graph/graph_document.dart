import 'dart:convert';

/// 关系图类型（视图模板）
///
/// 白板、思维导图、人物关系图与地图共用同一份「节点 + 连线」结构，
/// 只以类型区分新建时的默认模板与列表上的标识。
enum GraphKind {
  /// 白板：自由摆放的便签与连线
  whiteboard('whiteboard', '白板'),

  /// 思维导图：以中心主题向左右展开的树
  mindMap('mindMap', '思维导图'),

  /// 人物关系图：角色节点与带说明的关系线
  relation('relation', '人物关系'),

  /// 地图：底图上的据点、路线与区域
  map('map', '地图');

  /// 类型唯一标识（用于持久化）
  final String id;

  /// 类型显示名称
  final String label;

  const GraphKind(this.id, this.label);

  /// 根据标识解析类型，未知标识回退为白板
  static GraphKind fromId(String id) =>
      values.firstWhere((k) => k.id == id, orElse: () => GraphKind.whiteboard);
}

/// 分组容器
///
/// 分组只记录名称与配色，范围由成员节点的位置实时算出：
/// 拖动成员节点时容器自动跟着变形，无需另外保存矩形。
class GraphGroup {
  GraphGroup({required this.id, required this.title, this.colorHex = ''});

  /// 分组唯一标识
  final String id;

  /// 分组名称（如「主角团」「反派」）
  String title;

  /// 分组配色（#RRGGBB，空表示跟随主题）
  String colorHex;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'title': title,
    if (colorHex.isNotEmpty) 'color': colorHex,
  };

  factory GraphGroup.fromJson(Map<String, dynamic> json) => GraphGroup(
    id: json['id'] as String? ?? '',
    title: json['title'] as String? ?? '未命名分组',
    colorHex: json['color'] as String? ?? '',
  );
}

/// 关系图中的一个节点
///
/// 坐标是画布坐标系下的左上角位置，与缩放平移无关；
/// 文本节点只有一行主文本，长文本由界面按省略号截断。
class GraphNode {
  GraphNode({
    required this.id,
    required this.text,
    required this.x,
    required this.y,
    this.width = 150,
    this.height = 56,
    this.colorHex = '',
    this.parentId = '',
    this.collapsed = false,
    this.groupId = '',
    this.settingUuid = '',
  });

  /// 节点唯一标识
  final String id;

  /// 节点文本
  String text;

  /// 画布坐标 X（左上角）
  double x;

  /// 画布坐标 Y（左上角）
  double y;

  /// 节点宽度
  double width;

  /// 节点高度
  double height;

  /// 节点底色（#RRGGBB，空表示使用主题色）
  String colorHex;

  /// 父节点标识（空表示根节点）
  ///
  /// 只有思维导图使用：父子关系同时决定连线与自动布局的层级，
  /// 白板等模板的节点该字段为空，按自由摆放处理。
  String parentId;

  /// 是否折叠（折叠后其子树不参与布局与渲染）
  bool collapsed;

  /// 所属分组标识（空表示不在分组中）
  String groupId;

  /// 关联的设定项 uuid（空表示纯手写节点）
  ///
  /// 由图鉴「角色卡生成节点」写入，便于回查书籍设定，
  /// 不参与画布渲染逻辑，只用于标识来源。
  String settingUuid;

  /// 复制一份节点
  GraphNode copy() => GraphNode(
    id: id,
    text: text,
    x: x,
    y: y,
    width: width,
    height: height,
    colorHex: colorHex,
    parentId: parentId,
    collapsed: collapsed,
    groupId: groupId,
    settingUuid: settingUuid,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'text': text,
    'x': x,
    'y': y,
    'w': width,
    'h': height,
    if (colorHex.isNotEmpty) 'color': colorHex,
    if (parentId.isNotEmpty) 'parent': parentId,
    if (collapsed) 'collapsed': true,
    if (groupId.isNotEmpty) 'group': groupId,
    if (settingUuid.isNotEmpty) 'setting': settingUuid,
  };

  factory GraphNode.fromJson(Map<String, dynamic> json) => GraphNode(
    id: json['id'] as String? ?? '',
    text: json['text'] as String? ?? '',
    x: _doubleOf(json['x']),
    y: _doubleOf(json['y']),
    width: _doubleOf(json['w'], 150),
    height: _doubleOf(json['h'], 56),
    colorHex: json['color'] as String? ?? '',
    parentId: json['parent'] as String? ?? '',
    collapsed: json['collapsed'] as bool? ?? false,
    groupId: json['group'] as String? ?? '',
    settingUuid: json['setting'] as String? ?? '',
  );
}

/// 关系图中的一条连线
class GraphEdge {
  GraphEdge({
    required this.id,
    required this.fromId,
    required this.toId,
    this.label = '',
  });

  /// 连线唯一标识
  final String id;

  /// 起点节点标识
  final String fromId;

  /// 终点节点标识
  final String toId;

  /// 连线说明（如「师徒」「敌对」）
  String label;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'from': fromId,
    'to': toId,
    if (label.isNotEmpty) 'label': label,
  };

  factory GraphEdge.fromJson(Map<String, dynamic> json) => GraphEdge(
    id: json['id'] as String? ?? '',
    fromId: json['from'] as String? ?? '',
    toId: json['to'] as String? ?? '',
    label: json['label'] as String? ?? '',
  );
}

/// 一份完整的关系图文档
///
/// 一个文件即一份图谱：节点、连线、分组与视图参数一起保存，
/// 与章节正文相互独立，不进入章节归档包。
class GraphDocument {
  GraphDocument({
    required this.id,
    required this.title,
    required this.kind,
    required this.createdAt,
    required this.updatedAt,
    List<GraphNode>? nodes,
    List<GraphEdge>? edges,
    List<GraphGroup>? groups,
  }) : nodes = nodes ?? <GraphNode>[],
       edges = edges ?? <GraphEdge>[],
       groups = groups ?? <GraphGroup>[];

  /// 图谱唯一标识（同时作为文件名）
  final String id;

  /// 图谱标题
  String title;

  /// 图谱类型
  final GraphKind kind;

  /// 创建时间
  final DateTime createdAt;

  /// 最近修改时间
  DateTime updatedAt;

  /// 全部节点
  final List<GraphNode> nodes;

  /// 全部连线
  final List<GraphEdge> edges;

  /// 全部分组
  final List<GraphGroup> groups;

  /// 按标识查找节点，找不到返回 null
  GraphNode? findNode(String id) {
    for (final node in nodes) {
      if (node.id == id) return node;
    }
    return null;
  }

  /// 按标识查找分组，找不到返回 null
  GraphGroup? findGroup(String id) {
    for (final group in groups) {
      if (group.id == id) return group;
    }
    return null;
  }

  /// 取分组内的全部节点（按文档内顺序）
  List<GraphNode> nodesOfGroup(String groupId) => groupId.isEmpty
      ? const <GraphNode>[]
      : nodes.where((n) => n.groupId == groupId).toList(growable: false);

  /// 取与指定节点相连的全部连线
  List<GraphEdge> edgesOf(String nodeId) =>
      edges.where((e) => e.fromId == nodeId || e.toId == nodeId).toList();

  /// 取指定节点的直接子节点（按文档内顺序）
  List<GraphNode> childrenOf(String id) =>
      nodes.where((n) => n.parentId == id).toList(growable: false);

  /// 根节点：没有父节点，或父节点已不存在的节点
  List<GraphNode> get roots => nodes
      .where((n) => n.parentId.isEmpty || findNode(n.parentId) == null)
      .toList(growable: false);

  /// [ancestorId] 是否为 [nodeId] 的祖先（含自身）
  bool isAncestorOf(String ancestorId, String nodeId) {
    String cursor = nodeId;
    for (int guard = 0; guard <= nodes.length; guard++) {
      if (cursor == ancestorId) return true;
      final node = findNode(cursor);
      if (node == null || node.parentId.isEmpty) return false;
      cursor = node.parentId;
    }
    return false;
  }

  /// 序列化为 JSON 文本
  String encode() => jsonEncode(<String, dynamic>{
    'version': 1,
    'id': id,
    'title': title,
    'kind': kind.id,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'nodes': nodes.map((n) => n.toJson()).toList(),
    'edges': edges.map((e) => e.toJson()).toList(),
    'groups': groups.map((g) => g.toJson()).toList(),
  });

  /// 从 JSON 文本还原，格式不合法时抛出 [FormatException]
  factory GraphDocument.decode(String source) {
    final Object? raw = jsonDecode(source);
    if (raw is! Map<String, dynamic>) {
      throw const FormatException('关系图文件格式不正确');
    }
    final List<GraphNode> nodes = <GraphNode>[];
    final Object? rawNodes = raw['nodes'];
    if (rawNodes is List) {
      for (final item in rawNodes) {
        if (item is Map<String, dynamic>) nodes.add(GraphNode.fromJson(item));
      }
    }
    final List<GraphEdge> edges = <GraphEdge>[];
    final Object? rawEdges = raw['edges'];
    if (rawEdges is List) {
      for (final item in rawEdges) {
        if (item is Map<String, dynamic>) edges.add(GraphEdge.fromJson(item));
      }
    }
    final List<GraphGroup> groups = <GraphGroup>[];
    final Object? rawGroups = raw['groups'];
    if (rawGroups is List) {
      for (final item in rawGroups) {
        if (item is Map<String, dynamic>) groups.add(GraphGroup.fromJson(item));
      }
    }
    return GraphDocument(
      id: raw['id'] as String? ?? '',
      title: raw['title'] as String? ?? '未命名图谱',
      kind: GraphKind.fromId(raw['kind'] as String? ?? GraphKind.whiteboard.id),
      createdAt: _dateOf(raw['createdAt']),
      updatedAt: _dateOf(raw['updatedAt']),
      nodes: nodes,
      edges: edges,
      groups: groups,
    );
  }
}

/// 宽容读取浮点数
double _doubleOf(Object? value, [double fallback = 0]) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? fallback;
  return fallback;
}

/// 宽容读取时间，缺失时取当前时间
DateTime _dateOf(Object? value) {
  if (value is String) return DateTime.tryParse(value) ?? DateTime.now();
  return DateTime.now();
}

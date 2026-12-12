// widget golden（像素级快照）测试骨架
//
// golden 测试需要一份基准图才能比对，而基准图和本机的字体渲染、默认主题、
// 设备像素比强相关，只能在固定环境里生成一次后随仓库提交。当前仓库还没有
// 基准图，所以这里默认跳过，避免没有基准时 CI 永远红灯。
//
// 生成基准图（在有 Flutter 环境的机器上执行）：
//   flutter test --update-goldens test/goldens
// 生成后把 test/goldens/goldens/ 下的 PNG 一起提交，再移除各用例的 skip，
// 之后的改动若改变了这些页面的外观，测试会直接报出差异图。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quick_write/core/services/cloud_sync/sync_models.dart';
import 'package:quick_write/pages/home/bookshelf/widgets/empty_bookshelf.dart';
import 'package:quick_write/pages/home/cloud_sync/widgets/sync_preview_dialog.dart';

/// 基准图未生成前跳过，生成并提交后删掉该常量即可启用回归
const String _skipReason =
    '缺基准图：先执行 flutter test --update-goldens test/goldens 并提交 test/goldens/goldens/*.png';

void main() {
  testWidgets('书架空态外观快照', (tester) async {
    await tester.binding.setSurfaceSize(const Size(412, 892));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(const MaterialApp(home: EmptyBookshelf()));
    await tester.pumpAndSettle();

    await expectLater(
      find.byType(EmptyBookshelf),
      matchesGoldenFile('goldens/bookshelf_empty.png'),
    );
  }, skip: _skipReason);

  testWidgets('同步预演弹窗外观快照', (tester) async {
    await tester.binding.setSurfaceSize(const Size(720, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final plan = SyncPlan(<SyncPlanItem>[
      SyncPlanItem(
        key: 'books/1/chapters/a.json',
        action: SyncAction.upload,
        local: LocalSyncFile(
          key: 'books/1/chapters/a.json',
          localPath: '/data/local/books/1/chapters/a.json',
          size: 1024,
          modifiedAt: DateTime(2026, 1, 1),
          contentHash: 'hash-a',
        ),
      ),
      SyncPlanItem(
        key: 'books/1/chapters/b.json',
        action: SyncAction.keepBoth,
        remote: RemoteSyncFile(
          key: 'books/1/chapters/b.json',
          etag: 'etag-b',
          size: 2048,
          modifiedAt: DateTime(2026, 1, 1),
        ),
      ),
    ]);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SyncPreviewDialog(
              result: SyncPreviewResult.done(plan: plan, message: '预演完成'),
              canSync: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await expectLater(
      find.byType(SyncPreviewDialog),
      matchesGoldenFile('goldens/sync_preview_dialog.png'),
    );
  }, skip: _skipReason);
}
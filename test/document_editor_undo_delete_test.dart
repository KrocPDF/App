import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krocpdf/core/utils/app_feedback.dart';
import 'package:krocpdf/features/tool_flow/presentation/document_editor_screen.dart';

void main() {
  testWidgets(
    'DocumentEditorScreen delete shows Undo SnackBar and restores deleted page',
    (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      container.read(documentEditorProvider.notifier).init([
        '/nonexistent/p1.jpg',
        '/nonexistent/p2.jpg',
      ], title: 'UndoTest');
      container.read(documentEditorProvider.notifier).selectPage(1);
      container.read(documentEditorProvider.notifier).rotateCurrentPage();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            scaffoldMessengerKey: AppFeedback.scaffoldMessengerKey,
            home: const DocumentEditorScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Page 2 of 2'), findsOneWidget);

      // Tap Delete in bottom toolbar
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      expect(find.text('Delete Page'), findsOneWidget);
      expect(
        find.textContaining('You can undo this immediately after deleting.'),
        findsOneWidget,
      );

      // Confirm Delete
      await tester.tap(find.widgetWithText(ElevatedButton, 'Delete'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(container.read(documentEditorProvider).pageCount, 1);
      expect(find.text('Page 1 of 1'), findsOneWidget);
      expect(find.text('Deleted page 2'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);

      // Tap Undo -> restores page 2 with its rotation intact
      await tester.tap(find.text('Undo'));
      await tester.pump();

      final restoredState = container.read(documentEditorProvider);
      expect(restoredState.pageCount, 2);
      expect(restoredState.selectedPageIndex, 1);
      expect(restoredState.currentPage?.rotationDegrees, 90);
      expect(find.text('Page 2 of 2'), findsOneWidget);
    },
  );
}

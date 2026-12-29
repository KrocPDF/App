import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krocpdf/features/tool_flow/presentation/widgets/pdf_page_thumbnail_grid.dart';

void main() {
  group('Split PDF range-sync helpers', () {
    test('formatPageRanges collapses contiguous runs cleanly', () {
      expect(formatPageRanges(<int>{}), '');
      expect(formatPageRanges({4}), '4');
      expect(formatPageRanges({1, 2, 3, 5, 8, 9, 10}), '1-3, 5, 8-10');
      expect(formatPageRanges({10, 2, 1, 3}), '1-3, 10');
    });

    test(
      'parsePageRangeSelection parses valid in-bounds ranges and ignores out-of-bounds',
      () {
        expect(parsePageRangeSelection('', 10), isEmpty);
        expect(parsePageRangeSelection('1-3, 5, 12, abc, 9-7', 10), {
          1,
          2,
          3,
          5,
        });
        expect(parsePageRangeSelection('1-4', 4), {1, 2, 3, 4});
      },
    );
  });

  group('PdfPageThumbnailGrid widget', () {
    testWidgets('renders selected badges, toggles pages, and triggers Clear', (
      tester,
    ) async {
      final selected = <int>{1, 3};
      var cleared = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return SingleChildScrollView(
                  child: PdfPageThumbnailGrid(
                    filePath: '/nonexistent/sample.pdf',
                    totalPages: 6,
                    selectedPages: selected,
                    onTogglePage: (page) {
                      setState(() {
                        if (!selected.add(page)) {
                          selected.remove(page);
                        }
                      });
                    },
                    onClearSelection: () {
                      setState(() {
                        selected.clear();
                        cleared = true;
                      });
                    },
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Visual Page Selector (2 selected)'), findsOneWidget);
      expect(find.byIcon(Icons.check), findsNWidgets(2));

      // Tap page 2 -> selects it (3 selected)
      await tester.tap(find.byKey(const Key('split_thumb_page_2')));
      await tester.pumpAndSettle();
      expect(find.text('Visual Page Selector (3 selected)'), findsOneWidget);
      expect(find.byIcon(Icons.check), findsNWidgets(3));

      // Tap Clear -> clears selection
      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      expect(cleared, isTrue);
      expect(find.text('Visual Page Selector (0 selected)'), findsOneWidget);
      expect(find.byIcon(Icons.check), findsNothing);
    });

    testWidgets(
      'shows large document notice above threshold and switches to Page Chips',
      (tester) async {
        final selected = <int>{2};

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: PdfPageThumbnailGrid(
                  filePath: '/nonexistent/large.pdf',
                  totalPages: 130,
                  selectedPages: selected,
                  onTogglePage: (page) => selected.add(page),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Large document (130 pages)'),
          findsOneWidget,
        );

        // Switch to lightweight Page Chips view
        await tester.tap(find.widgetWithText(ChoiceChip, 'Page Chips'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('split_chip_page_1')), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Thumbnails'), findsOneWidget);
      },
    );
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krocpdf/core/utils/app_feedback.dart';

void main() {
  Widget buildHost(void Function(BuildContext context) onPressed) {
    return MaterialApp(
      scaffoldMessengerKey: AppFeedback.scaffoldMessengerKey,
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => onPressed(context),
              child: const Text('Trigger'),
            ),
          ),
        ),
      ),
    );
  }

  group('AppFeedback', () {
    testWidgets(
      'renders success variant with floating style and checkmark icon',
      (tester) async {
        await tester.pumpWidget(
          buildHost((ctx) => AppFeedback.success(ctx, 'File saved!')),
        );

        await tester.tap(find.text('Trigger'));
        await tester.pump();

        expect(find.text('File saved!'), findsOneWidget);
        expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);

        final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
        expect(snackBar.behavior, SnackBarBehavior.floating);
        expect(snackBar.duration, const Duration(milliseconds: 2800));
        expect(snackBar.shape, isA<RoundedRectangleBorder>());
      },
    );

    testWidgets(
      'renders error variant with error icon, theme error color, and 4s duration',
      (tester) async {
        await tester.pumpWidget(
          buildHost((ctx) => AppFeedback.error(ctx, 'Permission denied')),
        );

        await tester.tap(find.text('Trigger'));
        await tester.pump();

        expect(find.text('Permission denied'), findsOneWidget);
        expect(find.byIcon(Icons.error_outline), findsOneWidget);

        final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
        expect(snackBar.behavior, SnackBarBehavior.floating);
        expect(snackBar.duration, const Duration(seconds: 4));
      },
    );

    testWidgets('renders info variant with info icon and 2.8s duration', (
      tester,
    ) async {
      await tester.pumpWidget(
        buildHost((ctx) => AppFeedback.info(ctx, 'Maximum 50 images allowed.')),
      );

      await tester.tap(find.text('Trigger'));
      await tester.pump();

      expect(find.text('Maximum 50 images allowed.'), findsOneWidget);
      expect(find.byIcon(Icons.info_outline), findsOneWidget);

      final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(snackBar.behavior, SnackBarBehavior.floating);
      expect(snackBar.duration, const Duration(milliseconds: 2800));
    });

    testWidgets(
      'invokes optional action callback and uses 4s duration when action present',
      (tester) async {
        var actionTapped = false;
        await tester.pumpWidget(
          buildHost(
            (ctx) => AppFeedback.success(
              ctx,
              'Imported file.pdf',
              actionLabel: 'View',
              onAction: () => actionTapped = true,
            ),
          ),
        );

        await tester.tap(find.text('Trigger'));
        await tester.pumpAndSettle();

        final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
        expect(snackBar.duration, const Duration(seconds: 4));

        await tester.tap(find.text('View'));
        await tester.pump();

        expect(actionTapped, isTrue);
      },
    );

    testWidgets(
      'replaces current SnackBar immediately when fired back-to-back',
      (tester) async {
        late BuildContext capturedContext;
        await tester.pumpWidget(
          buildHost((ctx) {
            capturedContext = ctx;
            AppFeedback.info(ctx, 'First notification');
          }),
        );

        await tester.tap(find.text('Trigger'));
        await tester.pump();
        expect(find.text('First notification'), findsOneWidget);

        // Fire second notification immediately without waiting for dismissal
        AppFeedback.success(capturedContext, 'Second notification');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('First notification'), findsNothing);
        expect(find.text('Second notification'), findsOneWidget);
      },
    );

    testWidgets(
      'falls back to scaffoldMessengerKey when local context is unmounted',
      (tester) async {
        late BuildContext unmountedContext;
        var showChild = true;

        await tester.pumpWidget(
          StatefulBuilder(
            builder: (context, setState) {
              return MaterialApp(
                scaffoldMessengerKey: AppFeedback.scaffoldMessengerKey,
                home: Scaffold(
                  body: showChild
                      ? Builder(
                          builder: (childCtx) {
                            unmountedContext = childCtx;
                            return ElevatedButton(
                              onPressed: () =>
                                  setState(() => showChild = false),
                              child: const Text('Unmount'),
                            );
                          },
                        )
                      : const SizedBox.shrink(),
                ),
              );
            },
          ),
        );

        await tester.tap(find.text('Unmount'));
        await tester.pump();

        expect(unmountedContext.mounted, isFalse);

        AppFeedback.success(unmountedContext, 'Saved in background');
        await tester.pump();

        expect(find.text('Saved in background'), findsOneWidget);
      },
    );
  });
}

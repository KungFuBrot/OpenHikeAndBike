import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openfitbike/ui/bar_chart.dart';
import 'package:openfitbike/ui/chart.dart';
import 'package:openfitbike/ui/stat_grid.dart';

void main() {
  group('The smooth line', () {
    test('goes through every point and never past them', () {
      final random = Random(3);
      var x = 0.0;
      final points = [
        for (var i = 0; i < 200; i++)
          ChartPoint(
            x += 0.5 + random.nextDouble() * 20,
            random.nextDouble() * 180,
          ),
      ];
      final line = SmoothLine(points);
      for (var i = 1; i < points.length; i++) {
        final (a, b) = (points[i - 1], points[i]);
        expect(line.at(a.x), closeTo(a.y, 1e-9));
        for (var t = 0.1; t < 1; t += 0.1) {
          expect(
            line.at(a.x + (b.x - a.x) * t),
            inInclusiveRange(min(a.y, b.y) - 1e-9, max(a.y, b.y) + 1e-9),
          );
        }
      }
    });

    test('stays straight where the values are', () {
      final line = SmoothLine(const [
        ChartPoint(0, 10),
        ChartPoint(5, 20),
        ChartPoint(20, 50),
      ]);
      expect(line.at(12), closeTo(34, 1e-9));
      expect(line.at(-5), 10);
      expect(line.at(99), 50);
    });

    test('copes with one point and with two at the same place', () {
      expect(SmoothLine(const [ChartPoint(3, 7)]).at(3), 7);
      final line = SmoothLine(const [
        ChartPoint(0, 1),
        ChartPoint(2, 5),
        ChartPoint(2, 9),
        ChartPoint(4, 3),
      ]);
      for (var x = 0.0; x <= 4; x += 0.25) {
        expect(line.at(x).isFinite, isTrue);
      }
    });
  });

  Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: SizedBox(width: 360, child: child)),
    ),
  );

  testWidgets('a chart takes new values, a marker and a finger', (
    tester,
  ) async {
    var points = [
      for (var i = 0; i < 40; i++) ChartPoint(i * 10, 80 + 20 * sin(i / 4)),
    ];
    Widget chart({double? marker}) => LineChart(
      label: 'Puls',
      points: points,
      color: Colors.red,
      // One gap, and a stretch with a single point after it.
      maxGap: 15,
      isLive: marker == null,
      band: (70, 90),
      marker: marker,
      formatX: (x) => '$x s',
      formatY: (y) => '${y.round()} bpm',
    );
    await show(tester, chart());
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    points = [...points, const ChartPoint(600, 140)];
    await show(tester, chart());
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(LineChart)),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.moveBy(const Offset(400, 0));
    await tester.pump();
    await gesture.up();
    // Glides on from where it is when the next place comes early.
    for (final marker in [100.0, 200.0, 550.0, 0.0]) {
      await show(tester, chart(marker: marker));
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a chart tells which point the finger is at', (tester) async {
    final touched = <double?>[];
    await show(
      tester,
      LineChart(
        label: 'Höhe',
        points: const [
          ChartPoint(0, 10),
          ChartPoint(500, 60),
          ChartPoint(1000, 20),
        ],
        color: Colors.green,
        maxGap: double.infinity,
        formatX: (x) => '$x m',
        formatY: (y) => '$y m',
        onTouch: touched.add,
      ),
    );
    await tester.pumpAndSettle();
    final box = tester.getRect(find.byType(LineChart));
    final gesture = await tester.startGesture(
      box.centerRight - const Offset(2, 0),
    );
    await tester.pump(const Duration(milliseconds: 200));
    // Many small steps, but only three points.
    for (var i = 0; i < 36; i++) {
      await gesture.moveBy(const Offset(-10, 0));
    }
    await gesture.up();
    await tester.pump();
    // The tap ends where the drag begins.
    expect(touched, [1000, null, 1000, 500, 0, null]);
  });

  testWidgets('the bubble stays inside and names the selected bar', (
    tester,
  ) async {
    var selected = 0;
    late StateSetter update;
    await show(
      tester,
      StatefulBuilder(
        builder: (context, setState) {
          update = setState;
          return BarChart(
            selected: selected,
            onSelected: (i) => update(() => selected = i),
            bars: [
              for (var i = 0; i < 12; i++)
                Bar('M$i', i == 3 ? 0 : i * 10.0, 'Wert ${i * 1000} km'),
            ],
          );
        },
      ),
    );
    await tester.pumpAndSettle();
    final box = tester.getRect(find.byType(BarChart));
    for (final i in [0, 3, 11]) {
      await tester.tap(find.text('M$i'));
      await tester.pumpAndSettle();
      final bubble = tester.getRect(find.text('Wert ${i * 1000} km'));
      expect(bubble.left, greaterThanOrEqualTo(box.left));
      expect(bubble.right, lessThanOrEqualTo(box.right));
      expect(bubble.top, greaterThanOrEqualTo(box.top));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('tiles fill their rows', (tester) async {
    for (final (count, rows) in [
      (1, [1]),
      (3, [3]),
      (4, [2, 2]),
      (5, [3, 2]),
      (7, [3, 2, 2]),
    ]) {
      await show(
        tester,
        StatGrid([for (var i = 0; i < count; i++) Stat('L$i', '$i')]),
      );
      final tops = [
        for (var i = 0; i < count; i++) tester.getTopLeft(find.text('L$i')).dy,
      ];
      expect([
        for (final top in tops.toSet()) tops.where((t) => t == top).length,
      ], rows);
    }
  });
}

// Widget tests for the upgraded community sighting report form.
//
// These verify the P2 additions render and behave: the new "Life stage" and
// "Density / size" fields (augmenting the existing Maturity/Breeding/Behaviour
// fields) and the optional photo capture affordance. The form only touches
// Firestore/Storage on submit and only builds a GoogleMap when "Pick on Map"
// is selected, so it renders safely in a pure widget test.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:field_friend/app_state.dart';
import 'package:field_friend/custom_code/widgets/locust_observation_widget.dart';

Widget _wrap(Widget child) {
  return ChangeNotifierProvider<FFAppState>.value(
    value: FFAppState(),
    child: MaterialApp(
      home: Scaffold(body: child),
    ),
  );
}

const _widget = LocustObservationWidget(
  primaryColor: Color(0xFF2E7D32),
  textColor: Colors.black,
);

void main() {
  testWidgets('report form renders the new life stage and density fields',
      (WidgetTester tester) async {
    await tester.pumpWidget(_wrap(_widget));
    // Let the post-frame map-init timer fire.
    await tester.pump(const Duration(milliseconds: 250));

    // New fields are present (optional fields get an "(Optional)" suffix).
    expect(find.text('Life stage (Optional)'), findsOneWidget);
    expect(find.text('Density / size (Optional)'), findsOneWidget);

    // Existing fields are still present (augmented, not replaced).
    expect(find.text('Maturity (Optional)'), findsOneWidget);
    expect(find.text('Behaviour (Optional)'), findsOneWidget);
  });

  testWidgets('photo section shows the optional add-photo affordance',
      (WidgetTester tester) async {
    await tester.pumpWidget(_wrap(_widget));
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Photo (Optional)'), findsOneWidget);
    expect(find.text('Add a photo'), findsOneWidget);
    expect(find.byIcon(Icons.add_a_photo_outlined), findsOneWidget);
  });

  testWidgets('life stage dropdown lists the FAO-aligned stages',
      (WidgetTester tester) async {
    await tester.pumpWidget(_wrap(_widget));
    await tester.pump(const Duration(milliseconds: 250));

    // The dropdown shows the hint "Select Life stage" until a value is picked.
    final lifeStageDropdownHint = find.text('Select Life stage');
    expect(lifeStageDropdownHint, findsOneWidget);

    await tester.ensureVisible(lifeStageDropdownHint);
    await tester.tap(lifeStageDropdownHint, warnIfMissed: false);
    await tester.pumpAndSettle();

    // The actionable early stage and the late stage must both be selectable.
    expect(find.text('Hopper band'), findsWidgets);
    expect(find.text('Mature adult'), findsWidgets);
  });
}

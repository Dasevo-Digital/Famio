import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../data/doctor_report.dart';
import '../data/week_plan.dart';
import '../widgets/deferred_page.dart';
import 'admin_screens.dart' deferred as admin;
import 'budget_screens.dart' deferred as budget;
import 'doctor_report_pdf.dart' deferred as report;
import 'kids_screens.dart' deferred as kids;
import 'location_screens.dart' deferred as location;
import 'meals_screens.dart' deferred as meals;
import 'medication_screens.dart' deferred as health;
import 'sos_alert_screen.dart' deferred as sos;
import 'timetable_screen.dart' deferred as timetable;
import 'week_plan_pdf.dart' deferred as weekplan;
import 'year_review_screen.dart' deferred as review;

// Rarely opened areas: the web app fetches their code on first use, which
// makes its first start about a quarter lighter (the server administration
// alone brings the whole time zone database; the map and the PDF packages
// come with "Wo ist wer?", an emergency, the year in review, the printed
// week plan and the report for the doctor). One library for all deferred
// imports, so the apps can load every part at start.

/// Every part, loaded once: the apps call this at start (their code is
/// there already), as do the tests.
Future<void> loadAllSections() => Future.wait([
  DeferredPage.ensure('admin', admin.loadLibrary),
  DeferredPage.ensure('budget', budget.loadLibrary),
  DeferredPage.ensure('kids', kids.loadLibrary),
  DeferredPage.ensure('timetable', timetable.loadLibrary),
  DeferredPage.ensure('meals', meals.loadLibrary),
  DeferredPage.ensure('health', health.loadLibrary),
  DeferredPage.ensure('location', location.loadLibrary),
  DeferredPage.ensure('sos', sos.loadLibrary),
  DeferredPage.ensure('review', review.loadLibrary),
  DeferredPage.ensure('weekplan', weekplan.loadLibrary),
  DeferredPage.ensure('report', report.loadLibrary),
]);

/// The week plan as a PDF (the PDF package comes with it).
Future<Uint8List> weekPlanPdf(WeekPlan plan) async {
  await DeferredPage.ensure('weekplan', weekplan.loadLibrary);
  return weekplan.weekPlanPdf(plan);
}

/// The report for the doctor as a PDF (the PDF package comes with it).
Future<Uint8List> doctorReportPdf(ReportText text) async {
  await DeferredPage.ensure('report', report.loadLibrary);
  return report.doctorReportPdf(text);
}

/// "Wo ist wer?" with the map (the map package comes with it).
Widget locationPage() => DeferredPage(
  id: 'location',
  load: location.loadLibrary,
  builder: (_) => location.LocationScreen(),
);

/// Where home is, for the weather only (the map package comes with it).
Widget homePlacePage(Place? place) => DeferredPage(
  id: 'location',
  load: location.loadLibrary,
  builder: (_) => location.PlaceEditor(place: place, home: true),
);

/// Someone's emergency, with the map.
Widget sosAlertPage(String alertId) => DeferredPage(
  id: 'sos',
  load: sos.loadLibrary,
  builder: (_) => sos.SosAlertScreen(alertId: alertId),
);

/// The year in review and its PDF (the PDF package comes with it).
Widget yearReviewPage({int? year}) => DeferredPage(
  id: 'review',
  load: review.loadLibrary,
  builder: (_) => review.YearReviewScreen(year: year),
);

Widget adminPage() => DeferredPage(
  id: 'admin',
  load: admin.loadLibrary,
  builder: (_) => admin.AdminScreen(),
);

Widget budgetPage() => DeferredPage(
  id: 'budget',
  load: budget.loadLibrary,
  builder: (_) => budget.BudgetScreen(),
);

Widget kidsPage() => DeferredPage(
  id: 'kids',
  load: kids.loadLibrary,
  builder: (_) => kids.KidsScreen(),
);

/// A child's page, with [timetable] at the timetable.
Widget childPage(String childId, {bool timetable = false}) => DeferredPage(
  id: 'kids',
  load: kids.loadLibrary,
  builder: (_) => kids.ChildScreen(childId: childId, timetable: timetable),
);

/// The timetables of all children who go to school.
Widget timetablePage() => DeferredPage(
  id: 'timetable',
  load: timetable.loadLibrary,
  builder: (_) => timetable.TimetableScreen(),
);

/// The child whose timetable that page is asked to show (a tapped reminder
/// for the school bag).
final requestedTimetable = ValueNotifier<String?>(null);

/// A pregnancy's page.
Widget pregnancyPage(String pregnancyId) => DeferredPage(
  id: 'kids',
  load: kids.loadLibrary,
  builder: (_) => kids.PregnancyScreen(pregnancyId: pregnancyId),
);

/// The family's subscriptions.
Widget subscriptionsPage() => DeferredPage(
  id: 'budget',
  load: budget.loadLibrary,
  builder: (_) => budget.SubscriptionsScreen(),
);

Widget mealsPage() => DeferredPage(
  id: 'meals',
  load: meals.loadLibrary,
  builder: (_) => meals.MealsScreen(),
);

Widget recipePage(String recipeId) => DeferredPage(
  id: 'meals',
  load: meals.loadLibrary,
  builder: (_) => meals.RecipeScreen(recipeId: recipeId),
);

Widget medicationPage() => DeferredPage(
  id: 'health',
  load: health.loadLibrary,
  builder: (_) => health.MedicationScreen(),
);

Future<void> openMedicationEditor(
  BuildContext context,
  Medication medication,
) async {
  await DeferredPage.ensure('health', health.loadLibrary);
  if (!context.mounted) return;
  await health.showMedicationEditor(context, medication: medication);
}

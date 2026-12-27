// What every page of one open drive report works with.
import '../../app/app_state.dart';
import '../../core/report/report_choices.dart';
import '../../core/report/report_model.dart';
import '../../core/report/report_words.dart';

class ReportView {
  final AppState app;
  final String sessionId, title;
  final ReportData d;
  final ReportModel m;
  final ReportFmt f;
  final ReportChoices choices;

  /// The part of the drive that is shown; null = to its end.
  final DateTime? from, to;

  /// The drive is on this phone, so its own file can be shared too.
  final bool onPhone;
  const ReportView({
    required this.app,
    required this.sessionId,
    required this.title,
    required this.d,
    required this.m,
    required this.f,
    required this.choices,
    required this.onPhone,
    this.from,
    this.to,
  });
}

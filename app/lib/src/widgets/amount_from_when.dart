import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n.dart';

/// Another amount for something booked every month: whether it holds from
/// [month] on (true) or for the months before as well (false, a typing
/// error); null when closed.
Future<bool?> askAmountFromWhen(BuildContext context, DateTime month) {
  final name = DateFormat.yMMMM(appLanguage).format(month);
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr.budgetNewAmountFromWhen),
      content: Text(tr.budgetNewAmountFromWhenHint(name)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tr.budgetNewAmountAllMonths),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr.budgetNewAmountFrom(name)),
        ),
      ],
    ),
  );
}

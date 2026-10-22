import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

const maxReportNoteLength = 500;

/// Why someone reports a sale. The ids are stored and checked by the rules.
enum ReportReason {
  spam('spam', 'Spam or a scam'),
  offensive('offensive', 'Offensive or inappropriate'),
  misleading('misleading', 'Wrong or misleading details'),
  over('over', 'The sale is over or cancelled'),
  other('other', 'Something else');

  const ReportReason(this.id, this.label);

  final String id;
  final String label;
}

/// One report per person per sale, so the document id is fixed.
String saleReportId(String saleId, String reporterId) =>
    '${saleId}_$reporterId';

Map<String, dynamic> saleReportData({
  required String saleId,
  required String reporterId,
  required ReportReason reason,
  required String note,
}) {
  final trimmed = note.trim();
  return {
    'saleId': saleId,
    'reporterId': reporterId,
    'reason': reason.id,
    if (trimmed.isNotEmpty) 'note': trimmed,
    'createdAt': FieldValue.serverTimestamp(),
  };
}

/// Saves a report. Returns false if this person already reported the sale.
Future<bool> submitSaleReport({
  required FirebaseFirestore firestore,
  required String saleId,
  required String reporterId,
  required ReportReason reason,
  String note = '',
}) async {
  final reference = firestore
      .collection('reports')
      .doc(saleReportId(saleId, reporterId));
  try {
    await reference.set(
      saleReportData(
        saleId: saleId,
        reporterId: reporterId,
        reason: reason,
        note: note,
      ),
    );
    return true;
  } on FirebaseException catch (error) {
    // Reports can't be overwritten, so a repeat report is refused.
    if (error.code == 'permission-denied') return false;
    rethrow;
  }
}

typedef SaleReportSubmitter =
    Future<bool> Function(ReportReason reason, String note);

Future<void> showReportSaleSheet(
  BuildContext context, {
  required SaleReportSubmitter onSubmit,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => ReportSaleSheet(onSubmit: onSubmit),
  );
}

class ReportSaleSheet extends StatefulWidget {
  const ReportSaleSheet({super.key, required this.onSubmit});

  final SaleReportSubmitter onSubmit;

  @override
  State<ReportSaleSheet> createState() => _ReportSaleSheetState();
}

class _ReportSaleSheetState extends State<ReportSaleSheet> {
  final noteController = TextEditingController();
  ReportReason? reason;
  bool busy = false;
  String? error;

  @override
  void dispose() {
    noteController.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    final chosen = reason;
    if (chosen == null) {
      setState(() => error = 'Choose a reason.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final saved = await widget.onSubmit(chosen, noteController.text);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            saved
                ? 'Thanks. BuyMour will review this sale.'
                : 'You already reported this sale. Thanks for letting us know.',
          ),
        ),
      );
    } catch (caught) {
      debugPrint('Could not report sale: $caught');
      if (mounted) {
        setState(() {
          busy = false;
          error =
              'Couldn’t send the report. Check your connection and try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          Semantics(
            header: true,
            child: const Text(
              'Report this sale',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Reports are private. The organizer won’t see who sent one.',
            style: TextStyle(color: colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          RadioGroup<ReportReason>(
            groupValue: reason,
            onChanged: (value) => setState(() {
              reason = value;
              error = null;
            }),
            child: Column(
              children: [
                for (final option in ReportReason.values)
                  RadioListTile<ReportReason>(
                    key: Key('report-${option.id}'),
                    value: option,
                    enabled: !busy,
                    contentPadding: EdgeInsets.zero,
                    title: Text(option.label),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('report-note'),
            controller: noteController,
            enabled: !busy,
            maxLength: maxReportNoteLength,
            minLines: 2,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Anything else we should know? (optional)',
              alignLabelWithHint: true,
            ),
          ),
          if (error != null)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  error!,
                  style: TextStyle(
                    color: colorScheme.error,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          FilledButton(
            key: const Key('report-submit'),
            onPressed: busy ? null : submit,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            child: busy
                ? const SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  )
                : const Text('Send report'),
          ),
          Align(
            child: TextButton(
              onPressed: () => openCommunityRules(context),
              child: const Text('Read the community rules'),
            ),
          ),
        ],
      ),
    );
  }
}

void openCommunityRules(BuildContext context) {
  Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => const CommunityRulesScreen()));
}

const communityRules = [
  (
    'Real, in-person sales only',
    'Garage, yard, estate, moving, church, and community sales that people can visit. No online-only stores or ads.',
  ),
  (
    'Be honest',
    'Use the real address, dates, and a fair description. Photos should show the sale or what’s for sale.',
  ),
  (
    'Nothing illegal or dangerous',
    'No weapons, drugs, alcohol, stolen goods, recalled items, or anything else that’s illegal to sell where you live.',
  ),
  (
    'Keep it family-friendly',
    'No hateful, violent, sexual, or harassing words or photos.',
  ),
  (
    'No spam or scams',
    'Don’t post the same sale more than once, ask for payment up front, or send people anywhere else.',
  ),
  (
    'Protect privacy',
    'Don’t include other people’s personal details, and keep faces out of photos unless they’re okay with it.',
  ),
];

class CommunityRulesScreen extends StatelessWidget {
  const CommunityRulesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Community rules')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          Text(
            'BuyMour works because people can trust what they find. Sales that break these rules can be hidden, and repeat problems can lose their account.',
            style: TextStyle(
              fontSize: 16,
              height: 1.45,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 20),
          for (final (title, text) in communityRules)
            Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.check_circle_outline, color: colorScheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          text,
                          style: TextStyle(
                            color: colorScheme.onSurfaceVariant,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          Text(
            'See something that breaks these rules? Use “Report this sale” on the sale page, or email beta@buymour.com.',
            style: TextStyle(
              color: colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

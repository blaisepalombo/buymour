import 'package:buymour2/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 11, 20, 12);

  test('shoppers load only sales that have not ended', () {
    final json = salesQueryFilter(ownerId: null, now: now).toJson();
    expect(json.toString(), contains('endsAt'));
    expect(json.toString(), isNot(contains('ownerId')));
  });

  test('a host also loads their own sales, ended or not', () {
    final json = salesQueryFilter(ownerId: 'host-1', now: now).toJson();
    final text = json.toString();
    expect(text, contains('endsAt'));
    expect(text, contains('ownerId'));
    expect(text, contains('host-1'));
    expect(text.toLowerCase(), contains('or'));
  });
}

// How the family calls a member („Oma“) is shown with the name (#623).
import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

void main() {
  FamilyMember member(String name, [String? relation]) => FamilyMember(
    id: 'm',
    username: 'm',
    displayName: name,
    relation: relation,
  );

  test('the relation goes in front of the name', () {
    expect(member('Ute', 'Oma').name, 'Oma Ute');
    expect(member('Ute').name, 'Ute');
    expect(member('Jan', 'Bonus-Papa').name, 'Bonus-Papa Jan');
  });

  test('a name that says it already stays as it is', () {
    expect(member('Oma', 'Oma').name, 'Oma');
    expect(member('Oma Ute', 'oma').name, 'Oma Ute');
    expect(member('Oma-Ute', 'Oma').name, 'Oma-Ute');
    expect(member('Bonus Papa Jan', 'Bonus-Papa').name, 'Bonus Papa Jan');
    // Only whole words count: Thomas is no grandmother.
    expect(member('Thomas', 'Oma').name, 'Oma Thomas');
  });

  test('the relation travels in JSON and is cleaned on the way in', () {
    final back = FamilyMember.fromJson(member('Ute', 'Oma').toJson());
    expect(back.relation, 'Oma');
    expect(member('Ute').toJson().containsKey('relation'), isFalse);
    expect(FamilyMember.cleanRelation('  Paten\ntante  '), 'Paten tante');
    expect(FamilyMember.cleanRelation('   '), isNull);
    expect(FamilyMember.cleanRelation(42), isNull);
    expect(
      FamilyMember.cleanRelation('x' * 40)!.length,
      FamilyMember.maxRelationLength,
    );
  });
}

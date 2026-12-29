import 'package:canto/core/vault.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final vault = Vault.create();

  test('text of any length and script comes back unchanged', () {
    for (final text in [
      'a',
      'Buy milk',
      'x' * 31,
      'x' * 32,
      'Größe, 牛乳を買う, 🥛 and\nmore lines ',
      'y' * 9000,
    ]) {
      final sealed = vault.seal(text, 'items.content');
      expect(Vault.isSealed(sealed), isTrue);
      expect(sealed.length, Vault.sealedLength(text));
      expect(sealed, isNot(contains('milk')));
      expect(vault.open(sealed, 'items.content'), text);
    }
  });

  test('the same text looks different every time and hides its length', () {
    final a = vault.seal('Buy milk', 'f');
    expect(a, isNot(vault.seal('Buy milk', 'f')));
    expect(a.length, vault.seal('Buy much more milk', 'f').length);
  });

  test('a changed, moved or foreign text does not open', () {
    final sealed = vault.seal('Buy milk', 'items.content');
    final last = sealed[40] == 'A' ? 'B' : 'A';
    final changed = sealed.replaceRange(40, 41, last);
    expect(vault.open(changed, 'items.content'), isNull);
    expect(vault.open(sealed, 'items.description'), isNull);
    expect(Vault.create().open(sealed, 'items.content'), isNull);
  });

  test('ordinary titles are never taken for locked text', () {
    for (final text in ['', '🔒', '🔒 Change the lock', '🔒${'a' * 80}', 'x']) {
      expect(Vault.isSealed(text), isFalse, reason: text);
      expect(vault.open(text, 'f'), isNull);
    }
  });

  test('the recovery code restores the same key', () {
    final code = vault.code;
    expect(
      code,
      matches(r'^([0-9A-HJKMNP-TV-Z]{4}-){8}[0-9A-HJKMNP-TV-Z]{4}$'),
    );
    final sealed = vault.seal('Secret', 'f');
    for (final typed in [
      code,
      code.toLowerCase().replaceAll('-', ' '),
      code.replaceAll('0', 'o').replaceAll('1', 'l'),
    ]) {
      expect(Vault.fromCode(typed).open(sealed, 'f'), 'Secret');
    }
  });

  // Made by released versions. These must work in every version to come.
  for (final (version, code, sealed) in [
    (
      '1.0.21',
      '0M81-P9HH-7H3N-4QB8-EDZ8-K54Z-NATW-1JYP-R62F',
      '🔒AcEVrAOcCvCfrf3XPPj-rAtdiZiN1zFByOEquK4k5x5KTt4a0d3FvgZyqDokSG9G09pJI2Z8Y8pECdVtYd4m63U',
    ),
    (
      '1.1.1',
      'A1JV-PH0X-6T8M-RF16-RY7B-Y61C-D9CZ-GVM6-53MB',
      '🔒AesmZWhb0kDrIcMFthGqSC0KifmwERVFnSM4RCndJ1YKrLfl50dZXvs-YNh1W4ezzs_J46lEyGmB3zldkHq5mAg',
    ),
  ]) {
    test('a key from version $version still opens its text', () {
      final old = Vault.fromCode(code);
      expect(old.code, code);
      expect(old.open(sealed, 'items.content'), 'Buy milk');
      final again = Vault.fromCode(old.code.toLowerCase());
      expect(
        again.open(old.seal('Tea', 'items.content'), 'items.content'),
        'Tea',
      );
    });
  }

  test('a mistyped recovery code is refused', () {
    final code = vault.code;
    final wrong = code.replaceRange(0, 1, code[0] == '7' ? '8' : '7');
    expect(() => Vault.fromCode(wrong), throwsFormatException);
    expect(() => Vault.fromCode(code.substring(5)), throwsFormatException);
    expect(() => Vault.fromCode(''), throwsFormatException);
    expect(() => Vault.fromCode('U' * 36), throwsFormatException);
  });

  test('the cipher agrees with the published AES-256-GCM vector', () async {
    // McGrew and Viega, test case 14.
    final box = await AesGcm.with256bits().encrypt(
      List.filled(16, 0),
      secretKey: SecretKey(List.filled(32, 0)),
      nonce: List.filled(12, 0),
    );
    String hex(List<int> b) =>
        b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    expect(hex(box.cipherText), 'cea7403d4d606b6e074ec5d3baf39d18');
    expect(hex(box.mac.bytes), 'd0d1c8a799996bf0265b98b5d48ab919');
  });
}

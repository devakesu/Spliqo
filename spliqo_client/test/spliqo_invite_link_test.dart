import 'package:flutter_test/flutter_test.dart';
import 'package:spliqo/core/utils/spliqo_invite_link.dart';

void main() {
  group('SpliqoInviteLink', () {
    test('builds canonical devakesu-spliqo join deep link', () {
      expect(
        SpliqoInviteLink.buildDeepLink('SPL7X2'),
        equals('devakesu-spliqo://join/SPL7X2'),
      );
    });

    test('extracts code from devakesu-spliqo deep link path and query', () {
      expect(
        SpliqoInviteLink.extractCodeFromQr('devakesu-spliqo://join/SPL7X2'),
        equals('SPL7X2'),
      );
      expect(
        SpliqoInviteLink.extractCodeFromQr(
          'devakesu-spliqo://join?code=AB12CD',
        ),
        equals('AB12CD'),
      );
      expect(
        SpliqoInviteLink.extractCodeFromQr(
          'devakesu-spliqo:///join/AbCdEfGhIjKlMnOpQrStUvWx123456_-',
        ),
        equals('AbCdEfGhIjKlMnOpQrStUvWx123456_-'),
      );
    });

    test('extracts code from legacy https://spliqo.app/join/ links', () {
      expect(
        SpliqoInviteLink.extractCodeFromQr('https://spliqo.app/join/ROOM99'),
        equals('ROOM99'),
      );
    });

    test('rejects non-Spliqo QR payloads and malformed URIs', () {
      expect(
        SpliqoInviteLink.extractCodeFromQr('https://evil.example/join/SPL7X2'),
        isNull,
      );
      expect(
        SpliqoInviteLink.extractCodeFromQr('upi://pay?pa=test@upi&am=100'),
        isNull,
      );
      expect(
        SpliqoInviteLink.extractCodeFromQr('devakesu-spliqo://login-callback'),
        isNull,
      );
      expect(
        SpliqoInviteLink.extractCodeFromQr('devakesu-spliqo://join/a/b'),
        isNull,
      );
      expect(
        SpliqoInviteLink.extractCodeFromQr('plain text not a link'),
        isNull,
      );
    });

    test('preserves case for long cryptographic tokens on submit', () {
      const token = 'AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-abCDE';
      expect(SpliqoInviteLink.normalizeForSubmit(token), equals(token));
      expect(
        SpliqoInviteLink.normalizeForSubmit('devakesu-spliqo://join/$token'),
        equals(token),
      );
    });

    test('uppercases short alphanumeric room codes on submit', () {
      expect(SpliqoInviteLink.normalizeForSubmit('spl7x2'), equals('SPL7X2'));
    });

    test('extracts token from pasted multi-line share message', () {
      const token = 'AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-abCDE';
      const message =
          'Join our split "Paragon Dinner" on Spliqo!\nLink: devakesu-spliqo://join/$token';
      expect(SpliqoInviteLink.extractCodeFromText(message), equals(token));
      expect(
        SpliqoInviteLink.extractCodeFromText('No link here at all'),
        isNull,
      );
    });

    test(
      'buildShareMessage includes host name, title, and extractable link',
      () {
        const token = 'AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-abCDE';
        final url = SpliqoInviteLink.buildDeepLink(token);
        final message = SpliqoInviteLink.buildShareMessage(
          hostName: 'Deva',
          sessionTitle: 'Paragon Dinner',
          inviteUrl: url,
        );

        expect(
          message,
          contains(
            'Deva invites you to join the split "Paragon Dinner" on Spliqo!',
          ),
        );
        expect(message, contains(url));
        expect(SpliqoInviteLink.extractCodeFromText(message), equals(token));

        final fallback = SpliqoInviteLink.buildShareMessage(
          hostName: '   ',
          sessionTitle: '',
          inviteUrl: url,
        );
        expect(
          fallback,
          contains('Host invites you to join the split "Split" on Spliqo!'),
        );
      },
    );

    test(
      'buildShareMessage includes host name, title, and extractable link',
      () {
        const token = 'AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-abCDE';
        final url = SpliqoInviteLink.buildDeepLink(token);
        final message = SpliqoInviteLink.buildShareMessage(
          hostName: 'Deva',
          sessionTitle: 'Paragon Dinner',
          inviteUrl: url,
        );

        expect(
          message,
          contains(
            'Deva invites you to join the split "Paragon Dinner" on Spliqo!',
          ),
        );
        expect(message, contains(url));
        expect(SpliqoInviteLink.extractCodeFromText(message), equals(token));

        final fallback = SpliqoInviteLink.buildShareMessage(
          hostName: '   ',
          sessionTitle: '',
          inviteUrl: url,
        );
        expect(
          fallback,
          contains('Host invites you to join the split "Split" on Spliqo!'),
        );
      },
    );

    test('isJoinDeepLink matches join host with or without code', () {
      expect(
        SpliqoInviteLink.isJoinDeepLink(Uri.parse('devakesu-spliqo://join')),
        isTrue,
      );
      expect(
        SpliqoInviteLink.isJoinDeepLink(
          Uri.parse('devakesu-spliqo://join/SPL7X2'),
        ),
        isTrue,
      );
      expect(
        SpliqoInviteLink.isJoinDeepLink(
          Uri.parse('devakesu-spliqo://login-callback?code=xyz'),
        ),
        isFalse,
      );
    });
  });
}

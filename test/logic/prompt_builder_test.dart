import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vision_live/domain/models.dart';
import 'package:vision_live/logic/prompt_builder.dart';
import 'package:vision_live/services/contracts.dart';

const _builder = PromptBuilder();

ChatMessage _msg(int i, MessageRole role, {List<String> images = const []}) =>
    ChatMessage(
      id: i,
      sessionId: 1,
      role: role,
      text: 'm$i',
      imagePaths: images,
      createdAt: DateTime.utc(2026, 1, 1, 0, 0, i),
    );

List<ChatMessage> _alternating(int n) => [
  for (var i = 0; i < n; i++)
    _msg(i, i.isEven ? MessageRole.user : MessageRole.assistant),
];

Uint8List _img(int tag) => Uint8List.fromList([tag]);

List<VlmTurn> _build({
  List<ChatMessage> history = const [],
  String userText = 'What is this?',
  Uint8List? frame,
  List<Uint8List> attachments = const [],
  String? placeName,
  String? languageCode,
  DateTime? now,
}) => _builder.build(
  history: history,
  userText: userText,
  frame: frame,
  attachments: attachments,
  placeName: placeName,
  languageCode: languageCode,
  now: now,
);

void main() {
  group('system turn', () {
    test('is first and has the system role and no images', () {
      final turns = _build();
      expect(turns.first.role, MessageRole.system);
      expect(turns.first.images, isEmpty);
      expect(turns.where((t) => t.role == MessageRole.system), hasLength(1));
    });

    test("asks to reply in the user's language, concisely, no markdown", () {
      final text = _build().first.text.toLowerCase();
      expect(text, contains('language'));
      expect(text, contains('same language'));
      expect(text, contains('concise'));
      expect(text, contains('markdown'));
      expect(text, contains('not use markdown'));
    });

    test('includes the place when given', () {
      final text = _build(placeName: 'Pune, India').first.text;
      expect(text, contains('Pune, India'));
    });

    test('omits any place sentence when placeName is null', () {
      final withPlace = _build(placeName: 'Pune').first.text;
      final without = _build().first.text;
      expect(without, isNot(contains('Pune')));
      expect(without, isNot(contains('near')));
      expect(without.length, lessThan(withPlace.length));
    });

    test('place with unicode and punctuation is included verbatim', () {
      const place = "São Paulo, \"Brasil\" — O'Higgins 🇧🇷";
      expect(_build(placeName: place).first.text, contains(place));
    });

    test('includes languageCode when given', () {
      final text = _build(languageCode: 'hi').first.text;
      expect(text, contains('"hi"'));
    });

    test('omits language code when null', () {
      final text = _build().first.text;
      expect(text, isNot(contains('language code')));
    });

    test('includes date and time when now is given', () {
      final text = _build(now: DateTime(2026, 3, 4, 5, 6)).first.text;
      expect(text, contains('2026-03-04'));
      expect(text, contains('05:06'));
    });

    test('date and time use the given value, zero-padded, 24h', () {
      final text = _build(now: DateTime(2026, 12, 31, 23, 59, 58)).first.text;
      expect(text, contains('2026-12-31 23:59'));
    });

    test('omits the date and time when now is null', () {
      final text = _build().first.text;
      expect(text, isNot(contains('date')));
      expect(RegExp(r'\d{4}-\d{2}-\d{2}').hasMatch(text), isFalse);
    });

    test('combines place, language and time', () {
      final text = _build(
        placeName: 'Kyoto',
        languageCode: 'ja',
        now: DateTime(2027, 1, 2, 3, 4),
      ).first.text;
      expect(text, contains('Kyoto'));
      expect(text, contains('"ja"'));
      expect(text, contains('2027-01-02 03:04'));
    });

    test('does not depend on history or user text', () {
      final a = _build().first.text;
      final b = _build(
        history: _alternating(9),
        userText: 'other',
        frame: _img(1),
        attachments: [_img(2)],
      ).first.text;
      expect(b, a);
    });
  });

  group('history', () {
    test('empty history gives only system and user turns', () {
      final turns = _build();
      expect(turns, hasLength(2));
      expect(turns.last.role, MessageRole.user);
    });

    for (final n in [1, 2, 5, 6]) {
      test('with $n messages all are kept in order', () {
        final turns = _build(history: _alternating(n));
        expect(turns, hasLength(n + 2));
        final mid = turns.sublist(1, turns.length - 1);
        expect(mid.map((t) => t.text), [for (var i = 0; i < n; i++) 'm$i']);
        expect(mid.map((t) => t.role), [
          for (var i = 0; i < n; i++)
            i.isEven ? MessageRole.user : MessageRole.assistant,
        ]);
      });
    }

    for (final n in [7, 10, 100]) {
      test('with $n messages only the last 6 are kept', () {
        final turns = _build(history: _alternating(n));
        expect(turns, hasLength(1 + PromptBuilder.maxHistoryTurns + 1));
        expect(turns.sublist(1, 7).map((t) => t.text), [
          for (var i = n - 6; i < n; i++) 'm$i',
        ]);
      });
    }

    test('maxHistoryTurns is 6', () {
      expect(PromptBuilder.maxHistoryTurns, 6);
    });

    test('history turns are text only, even if messages had images', () {
      final history = [
        for (var i = 0; i < 8; i++)
          _msg(
            i,
            i.isEven ? MessageRole.user : MessageRole.assistant,
            images: ['/img/$i.jpg', '/img/$i-b.jpg'],
          ),
      ];
      final turns = _build(history: history);
      for (final t in turns.sublist(0, turns.length - 1)) {
        expect(t.images, isEmpty);
      }
    });

    test('system messages in history are skipped', () {
      final history = [
        _msg(0, MessageRole.system),
        _msg(1, MessageRole.user),
        _msg(2, MessageRole.system),
        _msg(3, MessageRole.assistant),
      ];
      final turns = _build(history: history);
      expect(turns, hasLength(4));
      expect(turns.sublist(1, 3).map((t) => t.text), ['m1', 'm3']);
      expect(turns.where((t) => t.role == MessageRole.system), hasLength(1));
    });

    test('system messages do not count toward the 6-message window', () {
      // 8 user/assistant messages interleaved with system messages.
      final history = <ChatMessage>[];
      var id = 0;
      for (var i = 0; i < 8; i++) {
        history.add(_msg(id++, MessageRole.system));
        history.add(
          ChatMessage(
            sessionId: 1,
            role: i.isEven ? MessageRole.user : MessageRole.assistant,
            text: 'k$i',
            createdAt: DateTime.utc(2026),
          ),
        );
      }
      history.add(_msg(id++, MessageRole.system));
      final turns = _build(history: history);
      expect(turns, hasLength(8));
      expect(turns.sublist(1, 7).map((t) => t.text), [
        'k2',
        'k3',
        'k4',
        'k5',
        'k6',
        'k7',
      ]);
    });

    test('history of only system messages yields no history turns', () {
      final turns = _build(
        history: [_msg(0, MessageRole.system), _msg(1, MessageRole.system)],
      );
      expect(turns, hasLength(2));
    });

    test('consecutive same-role messages are kept as is', () {
      final history = [
        _msg(0, MessageRole.user),
        _msg(1, MessageRole.user),
        _msg(2, MessageRole.assistant),
      ];
      final turns = _build(history: history);
      expect(turns.sublist(1, 4).map((t) => t.role), [
        MessageRole.user,
        MessageRole.user,
        MessageRole.assistant,
      ]);
    });

    test('history text is passed through unchanged (no trimming)', () {
      final history = [
        ChatMessage(
          sessionId: 1,
          role: MessageRole.assistant,
          text: '  multi\nline 🙂  ',
          createdAt: DateTime.utc(2026),
        ),
      ];
      expect(_build(history: history)[1].text, '  multi\nline 🙂  ');
    });

    test('history list is not mutated', () {
      final history = [
        _msg(0, MessageRole.system),
        ..._alternating(10),
        _msg(99, MessageRole.system),
      ];
      final snapshot = [...history];
      _build(history: history, frame: _img(1), attachments: [_img(2)]);
      expect(history, hasLength(snapshot.length));
      for (var i = 0; i < history.length; i++) {
        expect(identical(history[i], snapshot[i]), isTrue);
      }
    });

    test('works with an unmodifiable history list', () {
      final history = List<ChatMessage>.unmodifiable(_alternating(8));
      expect(() => _build(history: history), returnsNormally);
    });
  });

  group('final user turn', () {
    test('is last, user role, and carries the question', () {
      final last = _build(userText: 'What is this?').last;
      expect(last.role, MessageRole.user);
      expect(last.text, 'What is this?');
      expect(last.images, isEmpty);
    });

    test('user text is trimmed', () {
      expect(_build(userText: '  hi there \n').last.text, 'hi there');
    });

    test('inner whitespace and unicode are preserved', () {
      const q = 'Was ist das?\nUnd das 🤔';
      expect(_build(userText: q).last.text, q);
    });

    for (final blank in ['', ' ', '   ', '\n', '\t \n ', ' ']) {
      test('blank userText ${blank.codeUnits} falls back to default', () {
        final last = _build(userText: blank).last;
        expect(last.text, 'Describe what you see.');
        expect(PromptBuilder.defaultUserText, 'Describe what you see.');
      });
    }

    test('blank userText with images still ends with the default', () {
      final last = _build(
        userText: ' ',
        frame: _img(1),
        attachments: [_img(2)],
      );
      expect(last.last.text, endsWith('\nDescribe what you see.'));
    });

    test('images are frame first then attachments in order', () {
      final frame = _img(0);
      final atts = [_img(1), _img(2), _img(3)];
      final last = _build(frame: frame, attachments: atts).last;
      expect(last.images, hasLength(4));
      expect(identical(last.images[0], frame), isTrue);
      for (var i = 0; i < 3; i++) {
        expect(identical(last.images[i + 1], atts[i]), isTrue);
      }
    });

    test('images without frame are the attachments in order', () {
      final atts = [_img(5), _img(6)];
      final last = _build(attachments: atts).last;
      expect(last.images.map((b) => b.first), [5, 6]);
    });

    test('attachments list is not mutated', () {
      final atts = [_img(1), _img(2)];
      _build(frame: _img(0), attachments: atts);
      expect(atts.map((b) => b.first), [1, 2]);
    });

    group('image explanation numbering', () {
      test('frame only: one image, no attachment numbering', () {
        final last = _build(frame: _img(0)).last;
        expect(last.images, hasLength(1));
        expect(last.text, isNot(contains('Image 2')));
        expect(last.text, isNot(contains('Images')));
        expect(last.text, isNot(contains('screenshot')));
        expect(last.text, endsWith('What is this?'));
      });

      test('frame + 1: image 1 camera, image 2 screenshot', () {
        final last = _build(frame: _img(0), attachments: [_img(1)]).last;
        expect(last.images, hasLength(2));
        expect(
          last.text,
          'Image 1 is the live camera view. Image 2 is a screenshot or photo '
          'provided by the user.\nWhat is this?',
        );
      });

      test('frame + 3: image 1 camera, images 2-4 screenshots', () {
        final last = _build(
          frame: _img(0),
          attachments: [_img(1), _img(2), _img(3)],
        ).last;
        expect(last.images, hasLength(4));
        expect(
          last.text,
          'Image 1 is the live camera view. Images 2-4 are screenshots or '
          'photos provided by the user.\nWhat is this?',
        );
      });

      test('no frame + 2: images 1-2 screenshots, no camera mention', () {
        final last = _build(attachments: [_img(1), _img(2)]).last;
        expect(last.images, hasLength(2));
        expect(
          last.text,
          'Images 1-2 are screenshots or photos provided by the user.\n'
          'What is this?',
        );
        expect(last.text, isNot(contains('camera')));
      });

      test('no frame + 1: image 1 is a screenshot', () {
        final last = _build(attachments: [_img(1)]).last;
        expect(
          last.text,
          'Image 1 is a screenshot or photo provided by the user.\n'
          'What is this?',
        );
        expect(last.text, isNot(contains('camera')));
      });

      test('no frame and no attachments: plain question, no images', () {
        final last = _build().last;
        expect(last.images, isEmpty);
        expect(last.text, 'What is this?');
        expect(last.text, isNot(contains('Image')));
      });

      test('the highest image number equals the image count', () {
        for (final hasFrame in [true, false]) {
          for (var n = 1; n <= 5; n++) {
            final last = _build(
              frame: hasFrame ? _img(0) : null,
              attachments: [for (var i = 0; i < n; i++) _img(i + 1)],
            ).last;
            final count = last.images.length;
            expect(count, n + (hasFrame ? 1 : 0));
            final nums = RegExp(r'\d+')
                .allMatches(last.text.split('\n').first)
                .map((m) => int.parse(m.group(0)!));
            expect(nums.reduce((a, b) => a > b ? a : b), count);
          }
        }
      });
    });

    test('an empty frame (0 bytes) still counts as a frame', () {
      final last = _build(frame: Uint8List(0), attachments: [_img(1)]).last;
      expect(last.images, hasLength(2));
      expect(last.text, startsWith('Image 1 is the live camera view.'));
    });
  });

  test('full layout: system, last 6 history, user with images', () {
    final turns = _build(
      history: _alternating(10),
      userText: '  ',
      frame: _img(0),
      attachments: [_img(1)],
      placeName: 'Pune',
    );
    expect(turns.length, 1 + 6 + 1);
    expect(turns.first.role, MessageRole.system);
    expect(turns.first.text, contains('Pune'));
    expect(turns[1].text, 'm4');
    expect(turns[6].text, 'm9');
    expect(turns.last.images.length, 2);
    expect(turns.last.text, contains('Image 1 is the live camera view'));
    expect(turns.last.text, endsWith('Describe what you see.'));
  });

  test('build is deterministic for the same input', () {
    List<String> render() => [
      for (final t in _build(
        history: _alternating(7),
        frame: _img(0),
        attachments: [_img(1)],
        placeName: 'X',
        languageCode: 'en',
        now: DateTime(2026),
      ))
        '${t.role}|${t.text}|${t.images.length}',
    ];
    expect(render(), render());
  });
}

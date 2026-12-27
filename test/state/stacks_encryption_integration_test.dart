import 'dart:convert';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:open_bitcoin_tracker/data/data.dart';
import 'package:open_bitcoin_tracker/services/stacks_auth_service.dart';
import 'package:open_bitcoin_tracker/services/stacks_crypto_service.dart';
import 'package:open_bitcoin_tracker/services/stacks_unlock_orchestrator.dart';
import 'package:open_bitcoin_tracker/state/state.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// End-to-end style tests against the real notifier + repository + crypto
/// stack, with platform plugins faked. These exercise the migration path,
/// lock/unlock cycles, and recovery from interrupted migrations — the parts
/// the unit tests for [StacksCryptoService] alone cannot cover.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<_Harness> build({Map<String, Object> initialPrefs = const {}}) async {
    SharedPreferences.setMockInitialValues(initialPrefs);
    final prefs = await SharedPreferences.getInstance();
    final secure = _FakeSecureStorage();
    final bio = _FakeBioVault();
    final crypto = StacksCryptoService(storage: secure, biometricVault: bio);
    final repo = AppStateRepository(prefs, crypto: crypto);
    final notifier = AppStateNotifier(repo);
    return _Harness(prefs, secure, bio, crypto, repo, notifier);
  }

  group('first-time PIN setup migrates plaintext stacks to ciphertext', () {
    test('non-empty stacks: plaintext gone, ciphertext present', () async {
      final h = await build(
        initialPrefs: const {
          'btc_tracker':
              '{"currency":"USD","stacks":[{"id":"a","name":"Cold","sats":100}]}',
        },
      );
      expect(h.notifier.stacks.length, 1);

      // Simulate the first-PIN setup flow.
      final dek = await h.crypto.initWithPin('1234');
      await h.notifier.adoptDek(dek);

      final raw = h.prefs.getString('btc_tracker')!;
      expect(raw, contains('stacksEnc'));
      expect(raw, isNot(contains('"stacks":[')));
      expect(raw, isNot(contains('Cold'))); // name not visible in ciphertext
    });

    test(
      'empty stacks first-PIN setup yields no ciphertext for nothing',
      () async {
        final h = await build();
        expect(h.notifier.stacks, isEmpty);

        final dek = await h.crypto.initWithPin('pw');
        await h.notifier.adoptDek(dek);

        // After adopting an empty stacks list, the envelope encrypts an empty
        // JSON list — still produces a stacksEnc field, which is correct: the
        // user has now opted into encryption, even with zero stacks.
        final raw = h.prefs.getString('btc_tracker')!;
        expect(raw, contains('stacksEnc'));
      },
    );
  });

  group('lock / unlock cycle', () {
    test('cold start with encrypted blob: notifier.stacks is empty until '
        'unlock', () async {
      // Pretend the user already migrated in a previous session. Manually
      // construct the on-disk state by running a setup once...
      final setup = await build(
        initialPrefs: const {
          'btc_tracker':
              '{"currency":"USD","stacks":[{"id":"a","name":"Cold","sats":100}]}',
        },
      );
      final dek = await setup.crypto.initWithPin('1234');
      await setup.notifier.adoptDek(dek);
      final encryptedRaw = setup.prefs.getString('btc_tracker')!;
      final secureBackup = setup.secure.snapshot();

      // ...then simulate a fresh process: new prefs map seeded with the
      // encrypted blob, new secure storage seeded with the wraps.
      SharedPreferences.setMockInitialValues({'btc_tracker': encryptedRaw});
      final prefs = await SharedPreferences.getInstance();
      final secure = _FakeSecureStorage()..restore(secureBackup);
      final bio = _FakeBioVault();
      final crypto2 = StacksCryptoService(storage: secure, biometricVault: bio);
      final repo2 = AppStateRepository(prefs, crypto: crypto2);
      final notifier2 = AppStateNotifier(repo2);

      expect(notifier2.stacksEncryptedAtRest, isTrue);
      expect(notifier2.isUnlocked, isFalse);
      expect(notifier2.stacks, isEmpty);

      // Unlock with PIN.
      final dek2 = await crypto2.unwrapDekWithPin('1234');
      expect(dek2, isNotNull);
      final ok = await notifier2.unlockWithDek(dek2!);
      expect(ok, isTrue);
      expect(notifier2.stacks.length, 1);
      expect(notifier2.stacks.single.name, 'Cold');
    });

    test('relock clears in-memory stacks but leaves disk envelope', () async {
      final h = await build(
        initialPrefs: const {
          'btc_tracker':
              '{"currency":"USD","stacks":[{"id":"a","name":"Cold","sats":100}]}',
        },
      );
      final dek = await h.crypto.initWithPin('pw');
      await h.notifier.adoptDek(dek);
      final encryptedRawBefore = h.prefs.getString('btc_tracker')!;

      h.notifier.relock();
      expect(h.notifier.stacks, isEmpty);
      expect(h.notifier.isUnlocked, isFalse);

      // Disk envelope is untouched.
      expect(h.prefs.getString('btc_tracker'), encryptedRawBefore);
    });

    test('settings save while locked re-emits envelope unchanged', () async {
      final h = await build(
        initialPrefs: const {
          'btc_tracker':
              '{"currency":"USD","stacks":[{"id":"a","name":"Cold","sats":100}]}',
        },
      );
      final dek = await h.crypto.initWithPin('pw');
      await h.notifier.adoptDek(dek);
      final beforeBlob =
          jsonDecode(h.prefs.getString('btc_tracker')!) as Map<String, dynamic>;

      h.notifier.relock();
      h.notifier.setCurrency(Currency.eur);
      // Settings churn is debounced; backgrounding must flush it through the
      // same single-blob path that re-emits the cached envelope.
      h.notifier.didChangeAppLifecycleState(AppLifecycleState.paused);
      await h.repo.drainPendingSaves();

      final afterBlob =
          jsonDecode(h.prefs.getString('btc_tracker')!) as Map<String, dynamic>;
      expect(afterBlob['currency'], 'EUR');
      expect(afterBlob['stacksEnc'], beforeBlob['stacksEnc']);
      expect(afterBlob.containsKey('stacks'), isFalse);
    });
  });

  group('unlocked save-path envelope reuse', () {
    test('settings-only save reuses the envelope byte-for-byte (no '
        're-encryption)', () async {
      final h = await build(
        initialPrefs: const {
          'btc_tracker':
              '{"currency":"USD","stacks":[{"id":"a","name":"Cold","sats":100}]}',
        },
      );
      final dek = await h.crypto.initWithPin('pw');
      await h.notifier.adoptDek(dek);
      final envBefore =
          (jsonDecode(h.prefs.getString('btc_tracker')!)
              as Map<String, dynamic>)['stacksEnc'];

      h.notifier.setCurrency(Currency.eur);
      h.notifier.flushPendingSave();
      await h.repo.drainPendingSaves();

      final blob =
          jsonDecode(h.prefs.getString('btc_tracker')!) as Map<String, dynamic>;
      expect(blob['currency'], 'EUR');
      // AES-GCM uses a random nonce, so a byte-identical envelope proves the
      // stacks were not re-encrypted — and definitely not nulled out.
      expect(blob['stacksEnc'], envBefore);
      expect(blob.containsKey('stacks'), isFalse);
    });

    test(
      'stack mutation re-encrypts: new envelope, correct round-trip',
      () async {
        final h = await build(
          initialPrefs: const {
            'btc_tracker':
                '{"currency":"USD","stacks":[{"id":"a","name":"Cold","sats":100}]}',
          },
        );
        final dek = await h.crypto.initWithPin('pw');
        await h.notifier.adoptDek(dek);
        final envBefore =
            (jsonDecode(h.prefs.getString('btc_tracker')!)
                as Map<String, dynamic>)['stacksEnc'];

        h.notifier.addStack(const Stack(id: 'b', name: 'Hot', sats: 5));
        await h.repo.drainPendingSaves();

        final blob =
            jsonDecode(h.prefs.getString('btc_tracker')!)
                as Map<String, dynamic>;
        expect(blob['stacksEnc'], isNotNull);
        expect(blob['stacksEnc'], isNot(envBefore));
        expect(blob['lockedStackCount'], 2);

        // New stacks are prepended to the top of the list.
        final stacks = await h.repo.decryptStacks(dek);
        expect(stacks!.map((s) => s.name), ['Hot', 'Cold']);
      },
    );
  });

  group('PIN change preserves stacks', () {
    test('rewrap with new PIN, decrypt envelope on next unlock', () async {
      final h = await build(
        initialPrefs: const {
          'btc_tracker':
              '{"currency":"USD","stacks":[{"id":"a","name":"Cold","sats":100}]}',
        },
      );
      final dek = await h.crypto.initWithPin('old');
      await h.notifier.adoptDek(dek);

      // Rewrap with new PIN (no need to touch the envelope).
      await h.crypto.rewrapPin(dek, 'new');

      // Unlock with new PIN succeeds, old PIN fails.
      expect(await h.crypto.unwrapDekWithPin('old'), isNull);
      final dek2 = await h.crypto.unwrapDekWithPin('new');
      expect(dek2, dek);

      h.notifier.relock();
      expect(await h.notifier.unlockWithDek(dek2!), isTrue);
      expect(h.notifier.stacks.single.name, 'Cold');
    });
  });

  group('disable-lock decrypt-back path', () {
    test('clearEncryptionAndSave returns blob to plaintext form', () async {
      final h = await build(
        initialPrefs: const {
          'btc_tracker':
              '{"currency":"USD","stacks":[{"id":"a","name":"Cold","sats":100}]}',
        },
      );
      final dek = await h.crypto.initWithPin('pw');
      await h.notifier.adoptDek(dek);

      await h.notifier.clearEncryptionAndSave();
      // Crypto wraps must also be wiped by the caller — that's the auth
      // service's responsibility, but we can verify the prefs side.
      final raw = h.prefs.getString('btc_tracker')!;
      expect(raw, contains('"name":"Cold"'));
      expect(raw, isNot(contains('stacksEnc')));
    });

    test('disable-lock immediately after a stack mutation does not leave an '
        'orphan envelope (write-chain race)', () async {
      final h = await build(
        initialPrefs: const {
          'btc_tracker':
              '{"currency":"USD","stacks":[{"id":"a","name":"Cold","sats":100}]}',
        },
      );
      final dek = await h.crypto.initWithPin('pw');
      await h.notifier.adoptDek(dek);

      // Reproduce the delete-last-stack → auto-disable sequence: removeStack
      // fires an un-awaited ENCRYPTING save, then clearEncryptionAndSave runs
      // synchronously before that save drains. Without the drain-first fix, the
      // in-flight encrypting save re-populates the envelope cache *after* it was
      // cleared, so the final plaintext save re-emits stacksEnc — which, once
      // the wraps are wiped, is undecryptable and the stacks are lost.
      h.notifier.removeStack('a');
      await h.notifier.clearEncryptionAndSave();
      await h.repo.drainPendingSaves();

      final raw = h.prefs.getString('btc_tracker')!;
      expect(
        raw,
        isNot(contains('stacksEnc')),
        reason: 'no encrypted envelope should survive disabling the lock',
      );
      final blob = jsonDecode(raw) as Map<String, dynamic>;
      expect(blob.containsKey('stacks'), isTrue);
      expect(blob['stacks'], isEmpty);
    });
  });

  group('interrupted lock changes', () {
    const seed = {
      'btc_tracker':
          '{"currency":"USD","stacks":[{"id":"a","name":"Cold","sats":100}]}',
    };
    StacksUnlockOrchestrator orchestrator(_Harness h) =>
        StacksUnlockOrchestrator(
          app: h.notifier,
          auth: StacksAuthService(
            storage: h.secure,
            elapsedRealtimeMs: () async => null,
          ),
          crypto: h.crypto,
        );
    Map<String, dynamic> saved(_Harness h) =>
        jsonDecode(h.prefs.getString('btc_tracker')!) as Map<String, dynamic>;

    test('turning the lock on or off saves the mode with the stacks', () async {
      final h = await build(initialPrefs: seed);
      final orch = orchestrator(h);
      await orch.initPinMode('1234');
      expect(saved(h)['stacksEnc'], isNotNull);
      expect(saved(h)['stacksAuthMode'], 'pin');

      await orch.switchToOff();
      expect(saved(h).containsKey('stacksEnc'), isFalse);
      expect(saved(h)['stacksAuthMode'], 'off');
      expect(saved(h)['stacks'], hasLength(1));
    });

    test('the old key goes only after the new mode is saved', () async {
      final h = await build(initialPrefs: seed);
      final orch = orchestrator(h);
      await orch.initPinMode('1234');
      final dek = h.notifier.currentDek!;

      final modesAtDelete = <Object?>[];
      h.secure.onDelete = (key) {
        if (key.startsWith('stacks_crypto_')) {
          modesAtDelete.add(saved(h)['stacksAuthMode']);
        }
      };
      expect(await orch.switchPinToDevice(dek), isTrue);
      expect(modesAtDelete, ['device', 'device']);

      h.bio.onDelete = () => modesAtDelete.add(saved(h)['stacksAuthMode']);
      modesAtDelete.clear();
      await orch.switchDeviceToPin(dek, '5678');
      expect(modesAtDelete, ['pin']);

      h.notifier.relock();
      expect(await orch.unlockWithPin('5678'), UnlockOutcome.success);
      expect(h.notifier.stacks.single.name, 'Cold');
    });

    test(
      'a PIN change is one write, and older two-value keys still open',
      () async {
        final h = await build(initialPrefs: seed);
        final dek = await h.crypto.initWithPin('1234');
        final writes = <String>[];
        h.secure.onWrite = writes.add;
        await h.crypto.rewrapPin(dek, '5678');
        expect(writes, hasLength(1));
        expect(await h.crypto.unwrapDekWithPin('5678'), dek);
        expect(await h.crypto.unwrapDekWithPin('1234'), isNull);

        // The layout written by v1.11.4 and earlier.
        const wrapKey = 'stacks_crypto_dek_wrapped_pin';
        final parts = h.secure.snapshot()[wrapKey]!.split(':');
        h.secure.restore({
          'stacks_crypto_kdf_salt': parts[0],
          wrapKey: parts[1],
        });
        expect(await h.crypto.hasPinWrappedDek(), isTrue);
        expect(await h.crypto.unwrapDekWithPin('5678'), dek);
      },
    );

    test('a reset drops the stacks and the lock before the keys', () async {
      final h = await build(initialPrefs: seed);
      final orch = orchestrator(h);
      await orch.initPinMode('1234');
      h.notifier.relock();
      final modes = <Object?>{};
      h.secure.onDelete = (_) => modes.add(saved(h)['stacksAuthMode']);
      await orch.resetEverything();
      expect(modes, {'off'});
      expect(saved(h).containsKey('stacksEnc'), isFalse);
      expect(saved(h)['stacks'], isEmpty);
    });

    test('a missing key never lets a new one replace the stacks', () async {
      final h = await build(initialPrefs: seed);
      final orch = orchestrator(h);
      await StacksAuthService(storage: h.secure).setPin('1234');
      await orch.initPinMode('1234');
      final envelope = saved(h)['stacksEnc'];
      h.notifier.relock();
      await h.crypto.removePinWrap();

      expect(await orch.unlockWithPin('1234'), UnlockOutcome.corruptBlob);
      await expectLater(orch.initPinMode('1234'), throwsStateError);
      await expectLater(orch.migrateOrInitDeviceMode(), throwsStateError);
      expect(await h.crypto.hasPinWrappedDek(), isFalse);
      expect(saved(h)['stacksEnc'], envelope);
    });
  });

  group('mid-migration crash recovery', () {
    test('orphan wrap with no envelope: PIN exists but stacks still '
        'plaintext', () async {
      // Simulate the order: initWithPin succeeded (wrap written), but the
      // adoptDek save was killed before SharedPreferences updated.
      SharedPreferences.setMockInitialValues(const {
        'btc_tracker':
            '{"currency":"USD","stacks":[{"id":"a","name":"Cold","sats":100}]}',
      });
      final prefs = await SharedPreferences.getInstance();
      final secure = _FakeSecureStorage();
      final bio = _FakeBioVault();
      final crypto = StacksCryptoService(storage: secure, biometricVault: bio);
      // Create the wrap as if a previous setup got that far.
      await crypto.initWithPin('1234');
      // SharedPreferences is still the pre-migration plaintext.

      final repo = AppStateRepository(prefs, crypto: crypto);
      final notifier = AppStateNotifier(repo);

      // Boot-time invariants: stacks readable, encryption considered NOT yet
      // active (no envelope on disk), wrap is orphaned.
      expect(notifier.stacks.length, 1);
      expect(notifier.stacksEncryptedAtRest, isFalse);
      expect(await crypto.hasPinWrappedDek(), isTrue);

      // The right behavior on boot is to wipe the orphan wrap so the user
      // can re-attempt setup. That reconciliation lives in the auth/lock
      // layer (next step). Here we just assert the data is recoverable.
    });
  });
}

class _Harness {
  _Harness(
    this.prefs,
    this.secure,
    this.bio,
    this.crypto,
    this.repo,
    this.notifier,
  );
  final SharedPreferences prefs;
  final _FakeSecureStorage secure;
  final _FakeBioVault bio;
  final StacksCryptoService crypto;
  final AppStateRepository repo;
  final AppStateNotifier notifier;
}

class _FakeSecureStorage implements FlutterSecureStorage {
  final Map<String, String> _data = {};
  void Function(String key)? onDelete;
  void Function(String key)? onWrite;

  Map<String, String> snapshot() => Map.of(_data);
  void restore(Map<String, String> from) {
    _data
      ..clear()
      ..addAll(from);
  }

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _data[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    onWrite?.call(key);
    if (value == null) {
      _data.remove(key);
    } else {
      _data[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    onDelete?.call(key);
    _data.remove(key);
  }

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeBioVault implements BiometricVault {
  String? _value;
  void Function()? onDelete;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<String?> read() async => _value;

  @override
  Future<void> write(String value) async {
    _value = value;
  }

  @override
  Future<void> delete() async {
    onDelete?.call();
    _value = null;
  }
}

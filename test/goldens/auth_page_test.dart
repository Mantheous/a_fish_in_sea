import 'dart:async';

import 'package:a_fish_in_sea/sync/auth_cubit.dart';
import 'package:a_fish_in_sea/sync/sync_client.dart';
import 'package:a_fish_in_sea/sync/view/auth/auth_page.dart';
import 'package:a_fish_in_sea/sync/view/auth/sea_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:mocktail/mocktail.dart';

class _Storage extends Mock implements Storage {}

void main() {
  for (final scenario in [
    (
      name: 'transport_error',
      button: 'Sign in',
      status: 0,
      body: '',
      error: 'Could not sign in. Check your connection and try again.',
    ),
    (
      name: 'bad_password',
      button: 'Sign in',
      status: 401,
      body: '{"detail":"Invalid credentials"}',
      error: 'Invalid credentials',
    ),
    (
      name: 'duplicate_account',
      button: 'Create account',
      status: 409,
      body: '{"detail":"Email already registered"}',
      error: 'Email already registered',
    ),
    (
      name: 'invalid_response',
      button: 'Sign in',
      status: 200,
      body: '<html>proxy fallback</html>',
      error: 'The server did not complete sign-in. Please try again.',
    ),
  ]) {
    testWidgets('${scenario.name} stays visible on sign-in card', (
      tester,
    ) async {
      final storage = _Storage();
      when(() => storage.read(any())).thenReturn(null);
      when(() => storage.write(any(), any())).thenAnswer((_) async {});
      HydratedBloc.storage = storage;
      var attempts = 0;
      final auth = AuthCubit(
        client: () => SyncClient(
          serverBase: () => '',
          accessToken: () => null,
          refreshAccessToken: () async => null,
          client: MockClient((_) async {
            attempts++;
            if (scenario.status == 0) {
              throw http.ClientException('Failed to fetch');
            }
            return http.Response(scenario.body, scenario.status);
          }),
        ),
      );
      addTearDown(auth.close);
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        BlocProvider.value(
          value: auth,
          child: const MaterialApp(
            debugShowCheckedModeBanner: false,
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: true),
              child: AuthPage(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        'newcomer@example.com',
      );
      await tester.tap(find.byType(TextField).last);
      await tester.pump();
      final password = tester.widget<EditableText>(
        find.byType(EditableText).last,
      );
      expect(password.focusNode.hasFocus, isTrue);
      tester.testTextInput.enterText('password123');
      await tester.pump(const Duration(seconds: 2));
      expect(password.controller.text, 'password123');
      expect(password.obscureText, isTrue);
      if (scenario.name == 'bad_password') {
        password.focusNode.unfocus();
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(AuthPage),
          matchesGoldenFile('auth_page_test.masked_password.png'),
        );
        await tester.tap(find.byType(TextField).last);
        await tester.pump();
      }
      await tester.tap(find.text(scenario.button));
      await tester.pumpAndSettle();
      expect(find.text(scenario.error), findsOneWidget);
      expect(auth.state.status, AuthStatus.signedOut);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Sign in'))
            .onPressed,
        isNotNull,
      );
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Create account'),
            )
            .onPressed,
        isNotNull,
      );
      await expectLater(
        find.byType(AuthPage),
        matchesGoldenFile('auth_page_test.${scenario.name}.png'),
      );
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.text(scenario.error), findsOneWidget);
    });
  }

  testWidgets('busy spinner stays visible on blue disabled button and retries', (
    tester,
  ) async {
    final storage = _Storage();
    when(() => storage.read(any())).thenReturn(null);
    when(() => storage.write(any(), any())).thenAnswer((_) async {});
    HydratedBloc.storage = storage;

    var attempts = 0;
    final pending = Completer<http.Response>();
    final auth = AuthCubit(
      client: () => SyncClient(
        serverBase: () => '',
        accessToken: () => null,
        refreshAccessToken: () async => null,
        client: MockClient((_) async {
          attempts++;
          if (attempts == 1) return pending.future;
          return http.Response('{"detail":"Invalid credentials"}', 401);
        }),
      ),
    );
    addTearDown(auth.close);

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      BlocProvider.value(
        value: auth,
        child: const MaterialApp(
          debugShowCheckedModeBanner: false,
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: AuthPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'user@example.com');
    await tester.enterText(find.byType(TextField).last, 'password123');
    await tester.tap(find.text('Sign in'));
    await tester.pump();

    final spinnerFinder = find.byType(CircularProgressIndicator);
    expect(spinnerFinder, findsOneWidget);
    final spinner = tester.widget<CircularProgressIndicator>(spinnerFinder);
    expect(spinner.color, Colors.white);
    expect(tester.getSize(spinnerFinder), const Size(18, 18));

    final buttonFinder = find.ancestor(
      of: spinnerFinder,
      matching: find.byType(FilledButton),
    );
    final button = tester.widget<FilledButton>(buttonFinder);
    expect(button.onPressed, isNull);
    expect(
      button.style?.backgroundColor?.resolve({WidgetState.disabled}),
      SeaPalette.blue,
    );
    expect(
      button.style?.foregroundColor?.resolve({WidgetState.disabled}),
      Colors.white,
    );
    final material = tester.widget<Material>(
      find.descendant(of: buttonFinder, matching: find.byType(Material)),
    );
    expect(material.color, SeaPalette.blue);

    pending.complete(http.Response('{"detail":"Invalid credentials"}', 401));
    await tester.pumpAndSettle();

    expect(spinnerFinder, findsNothing);
    expect(find.text('Invalid credentials'), findsOneWidget);

    final retryFinder = find.widgetWithText(FilledButton, 'Sign in');
    expect(tester.widget<FilledButton>(retryFinder).onPressed, isNotNull);
    await tester.tap(retryFinder);
    await tester.pumpAndSettle();

    expect(attempts, 2);
    expect(find.text('Invalid credentials'), findsOneWidget);
  });
}

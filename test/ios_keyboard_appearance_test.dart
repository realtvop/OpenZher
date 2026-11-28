import 'package:flutter/services.dart';
import 'package:flutter_app/ui/core/theme/ios_keyboard_appearance.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final textInput = SystemChannels.textInput;

  test(
    'uses the current iOS appearance for each text input connection',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final platformMessenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      platformMessenger.setMockMethodCallHandler(textInput, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(
        () => platformMessenger.setMockMethodCallHandler(textInput, null),
      );

      var brightness = Brightness.dark;
      final messenger = IosKeyboardAppearanceMessenger(
        platformMessenger,
        () => brightness,
      );
      final channel = MethodChannel(textInput.name, textInput.codec, messenger);
      final configuration = const TextInputConfiguration(
        inputType: TextInputType.number,
        inputAction: TextInputAction.next,
      ).toJson();

      await channel.invokeMethod<void>('TextInput.setClient', [
        1,
        configuration,
      ]);
      await channel.invokeMethod<void>('TextInput.updateConfig', configuration);
      await channel.invokeMethod<void>('TextInput.show');
      brightness = Brightness.light;
      await channel.invokeMethod<void>('TextInput.setClient', [
        2,
        configuration,
      ]);

      final darkConfiguration = {
        ...configuration,
        'keyboardAppearance': 'Brightness.dark',
      };
      expect(calls.map((call) => call.method), [
        'TextInput.setClient',
        'TextInput.updateConfig',
        'TextInput.show',
        'TextInput.setClient',
      ]);
      expect(calls.map((call) => call.arguments), [
        [1, darkConfiguration],
        darkConfiguration,
        null,
        [2, configuration],
      ]);
    },
  );
}

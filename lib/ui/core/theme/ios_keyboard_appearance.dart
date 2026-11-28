import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class OpenZherWidgetsBinding extends WidgetsFlutterBinding {
  @override
  BinaryMessenger createBinaryMessenger() {
    final messenger = super.createBinaryMessenger();
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return messenger;

    return IosKeyboardAppearanceMessenger(
      messenger,
      () => platformDispatcher.platformBrightness,
    );
  }
}

class IosKeyboardAppearanceMessenger extends BinaryMessenger {
  IosKeyboardAppearanceMessenger(this._messenger, this._platformBrightness);

  final BinaryMessenger _messenger;
  final Brightness Function() _platformBrightness;

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    final textInput = SystemChannels.textInput;
    if (channel != textInput.name || message == null) {
      return _messenger.send(channel, message);
    }

    // M3E fields omit EditableText.keyboardAppearance, which defaults to
    // light. Use the current iOS appearance whenever Flutter attaches a field.
    final call = textInput.codec.decodeMethodCall(message);
    switch (call.method) {
      case 'TextInput.setClient':
        final arguments = call.arguments as List<dynamic>;
        final configuration = arguments[1] as Map<String, dynamic>;
        configuration['keyboardAppearance'] = _platformBrightness().toString();
        message = textInput.codec.encodeMethodCall(call);
      case 'TextInput.updateConfig':
        final configuration = call.arguments as Map<String, dynamic>;
        configuration['keyboardAppearance'] = _platformBrightness().toString();
        message = textInput.codec.encodeMethodCall(call);
    }
    return _messenger.send(channel, message);
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) {
    _messenger.setMessageHandler(channel, handler);
  }

  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    PlatformMessageResponseCallback? callback,
  ) {
    // ignore: deprecated_member_use
    return _messenger.handlePlatformMessage(channel, data, callback);
  }
}

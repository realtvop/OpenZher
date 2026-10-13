enum OpenChannel {
  remote,
  bluetooth,
  dualRace,
}

class OpenDoorResult {
  final bool isSuccess;
  final OpenChannel channel;
  final String message;
  final int? errorCode;

  const OpenDoorResult({
    required this.isSuccess,
    required this.channel,
    required this.message,
    this.errorCode,
  });

  String get channelLabel {
    return switch (channel) {
      OpenChannel.remote => '远程网络',
      OpenChannel.bluetooth => '近场蓝牙',
      OpenChannel.dualRace => '双通道竞速',
    };
  }
}

// A stateful scripted radio for the device-settings tests: it keeps SELF_INFO / DEVICE_INFO state, applies the writes the
// firmware would, and can play the firmware variants (old, no key export, console missing).
import 'dart:async';
import 'dart:typed_data';

import 'package:meshsonar/radio/inbound.dart';
import 'package:meshsonar/radio/protocol.dart';
import 'package:meshsonar/radio/tools/tool_frames.dart';

import 'tools_rig.dart';

class DeviceRadioFake extends FakeToolsRadio {
  int manualAdd = 0, telemetry = 0, advertPolicy = 0, multiAcks = 0;
  int fwCode = 14;
  String fwVersion = 'v1.18.0';
  int pathHashMode = 0;

  /// What Radio settings writes (name, position, TX power, frequency settings, repeat mode).
  String name = 'INNO-OB-1';
  double lat = 0, lon = 0;
  int txDbm = 14;
  int freqKhz = 910525, bwHz = 62500, sf = 7, cr = 5;
  bool repeat = false;

  /// What GET_ALLOWED_REPEAT_FREQ answers; null = the firmware does not know the command.
  List<(int, int)>? repeatRanges;

  /// GET_BATT_AND_STORAGE commands answered.
  int batteryReads = 0;
  int blePin = 123456;
  int autoAddCfg = 0, autoAddHops = 0;
  bool autoAddSupported = true, batterySupported = true, keyExport = true, keyImport = true, cliSupported = true;
  int batteryMv = 3920;
  Uint8List key = Uint8List.fromList(List.generate(64, (i) => i + 1));
  Uint8List? importedKey;
  bool rebooted = false, reset = false;
  bool dropAfterReboot = true;
  final cliLog = <String>[];

  /// The board's sensor settings (null = the firmware does not answer GET_CUSTOM_VARS) and its default region.
  Map<String, String>? customVars = {'gps': '0', 'gps_interval': '900'};
  String? scopeName;
  Uint8List? scopeKey;

  /// A radio that acknowledges SET_OTHER_PARAMS but keeps the old values.
  bool lieAboutOther = false;

  DeviceRadioFake() {
    selfInfo = _self();
    onSend = _handle;
  }

  SelfInfoFrame _self() => SelfInfoFrame(
        advType: 1,
        txPowerDbm: txDbm,
        maxTxPowerDbm: 22,
        publicKey: Uint8List.fromList(List.filled(32, 7)),
        advLat: lat,
        advLon: lon,
        freqKhz: freqKhz,
        bwHz: bwHz,
        sf: sf,
        cr: cr,
        name: name,
        multiAcks: multiAcks,
        advertLocPolicy: advertPolicy,
        telemetryModes: telemetry,
        manualAdd: manualAdd,
      );

  @override
  Future<SelfInfoFrame?> readSelfInfo() async => _self();

  Frame _handle(Uint8List f) {
    switch (f[0]) {
      case Cmd.setOtherParams:
        if (!lieAboutOther) {
          manualAdd = f[1];
          telemetry = f[2];
          advertPolicy = f[3];
          multiAcks = f[4];
        }
        return const OkFrame();
      case Cmd.deviceQuery:
        return DeviceInfoFrame(
            firmwareVerCode: fwCode,
            maxContacts: 350,
            maxChannels: 40,
            manufacturer: 'Seeed Wio Tracker L1',
            firmwareVersion: fwVersion,
            clientRepeat: fwCode >= 9 ? (repeat ? 1 : 0) : null,
            pathHashMode: fwCode >= 10 ? pathHashMode : null,
            blePin: blePin);
      case ToolCmd.setAdvertName:
        name = String.fromCharCodes(f.sublist(1));
        return const OkFrame();
      case ToolCmd.setAdvertLatLon:
        final bd = ByteData.sublistView(f);
        lat = bd.getInt32(1, Endian.little) / 1e6;
        lon = bd.getInt32(5, Endian.little) / 1e6;
        return const OkFrame();
      case ToolCmd.setRadioTxPower:
        txDbm = ByteData.sublistView(f).getInt8(1);
        return const OkFrame();
      case ToolCmd.setRadioParams:
        final bd = ByteData.sublistView(f);
        final fk = bd.getUint32(1, Endian.little);
        final rep = f.length > 11 && f[11] != 0;
        if (rep && !(repeatRanges?.any((r) => fk >= r.$1 && fk <= r.$2) ?? repeatAllowedAt(fk))) return const ErrFrame(ErrCode.illegalArg);
        freqKhz = fk;
        bwHz = bd.getUint32(5, Endian.little);
        sf = f[9];
        cr = f[10];
        if (fwCode >= 9) repeat = rep;
        return const OkFrame();
      case Cmd.setPathHashMode:
        if (f[2] > 2) return const ErrFrame(ErrCode.illegalArg);
        pathHashMode = f[2];
        return const OkFrame();
      case Cmd.setDevicePin:
        final v = ByteData.sublistView(f).getUint32(1, Endian.little);
        if (v != 0 && (v < 100000 || v > 999999)) return const ErrFrame(ErrCode.illegalArg);
        blePin = v;
        return const OkFrame();
      case Cmd.getBattAndStorage:
        batteryReads++;
        return batterySupported ? BattAndStorageFrame(batteryMv: batteryMv, storageUsedKb: 100, storageTotalKb: 1000) : const ErrFrame(ErrCode.unsupportedCmd);
      case Cmd.getAutoAddConfig:
        return autoAddSupported ? AutoAddConfigFrame(autoAddCfg, autoAddHops) : const ErrFrame(ErrCode.unsupportedCmd);
      case Cmd.setAutoAddConfig:
        autoAddCfg = f[1];
        autoAddHops = f.length > 2 ? f[2] : 0;
        return const OkFrame();
      case Cmd.reboot:
        rebooted = true;
        if (dropAfterReboot) throw TimeoutException('no reply');
        return const OkFrame();
      case Cmd.factoryReset:
        reset = true;
        return const OkFrame();
      case Cmd.exportPrivateKey:
        return keyExport ? PrivateKeyFrame(Uint8List.fromList(key)) : const DisabledFrame();
      case Cmd.importPrivateKey:
        if (!keyImport) return const DisabledFrame();
        importedKey = Uint8List.fromList(f.sublist(1));
        return const OkFrame();
      case Cmd.setChannel:
        final i = channelList.indexWhere((c) => c.index == f[1]);
        final ch = RadioChannel(f[1], String.fromCharCodes(f.sublist(2, 34).takeWhile((b) => b != 0)), Uint8List.fromList(f.sublist(34, 50)));
        channelList = [...channelList];
        i < 0 ? channelList.add(ch) : channelList[i] = ch;
        return const OkFrame();
      case Cmd.getAllowedRepeatFreq:
        return repeatRanges == null ? const ErrFrame(ErrCode.unsupportedCmd) : AllowedRepeatFreqFrame(repeatRanges!);
      case Cmd.getCustomVars:
        return customVars == null ? const ErrFrame(ErrCode.unsupportedCmd) : CustomVarsFrame(Map.of(customVars!));
      case Cmd.setCustomVar:
        final t = String.fromCharCodes(f.sublist(1));
        final i = t.indexOf(':');
        if (customVars == null || i <= 0 || !customVars!.containsKey(t.substring(0, i))) return const ErrFrame(ErrCode.illegalArg);
        customVars![t.substring(0, i)] = t.substring(i + 1);
        return const OkFrame();
      case Cmd.getDefaultFloodScope:
        return DefaultFloodScopeFrame(scopeName, scopeKey);
      case Cmd.setDefaultFloodScope:
        if (f.length >= 48) {
          scopeName = String.fromCharCodes(f.sublist(1, 32).takeWhile((b) => b != 0));
          scopeKey = Uint8List.fromList(f.sublist(32, 48));
        } else {
          scopeName = scopeKey = null;
        }
        return const OkFrame();
      case Cmd.runCliCommand:
        cliLog.add(String.fromCharCodes(f.sublist(1)));
        return cliSupported ? CliReplyFrame('> ok') : const ErrFrame(ErrCode.unsupportedCmd);
    }
    return const ErrFrame(ErrCode.unsupportedCmd);
  }
}

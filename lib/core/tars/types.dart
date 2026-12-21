import 'package:pure_live/pkg/tars/codec/tars_struct.dart';
import 'package:pure_live/pkg/tars/codec/tars_displayer.dart';
import 'package:pure_live/pkg/tars/codec/tars_input_stream.dart';
import 'package:pure_live/pkg/tars/codec/tars_output_stream.dart';

/// Official web `UserId`: lUid(0), sGuid(1), sToken(2), sHuYaUA(3),
/// sCookie(4), iTokenType(5). No further tags exist in the bundle.
class HuyaUserId extends TarsStruct {
  int lUid = 0;
  String sGuid = "";
  String sToken = "";
  String sHuYaUA = "";
  String sCookie = "";
  int iTokenType = 0;

  @override
  void readFrom(TarsInputStream tarsInputStream) {
    lUid = tarsInputStream.read(lUid, 0, false);
    sGuid = tarsInputStream.read(sGuid, 1, false);
    sToken = tarsInputStream.read(sToken, 2, false);
    sHuYaUA = tarsInputStream.read(sHuYaUA, 3, false);
    sCookie = tarsInputStream.read(sCookie, 4, false);
    iTokenType = tarsInputStream.read(iTokenType, 5, false);
  }

  @override
  void writeTo(TarsOutputStream tarsOutputStream) {
    tarsOutputStream.write(lUid, 0);
    tarsOutputStream.write(sGuid, 1);
    tarsOutputStream.write(sToken, 2);
    tarsOutputStream.write(sHuYaUA, 3);
    tarsOutputStream.write(sCookie, 4);
    tarsOutputStream.write(iTokenType, 5);
  }

  @override
  Object deepCopy() {
    return HuyaUserId()
      ..lUid = lUid
      ..sGuid = sGuid
      ..sToken = sToken
      ..sHuYaUA = sHuYaUA
      ..sCookie = sCookie
      ..iTokenType = iTokenType;
  }

  @override
  void displayAsString(StringBuffer sb, int level) {
    TarsDisplayer tarsDisplayer = TarsDisplayer(sb, level: level);
    tarsDisplayer.DisplayInt(lUid, "lUid");
    tarsDisplayer.DisplayString(sGuid, "sGuid");
    tarsDisplayer.DisplayString(sToken, "sToken");
    tarsDisplayer.DisplayString(sHuYaUA, "sHuYaUA");
    tarsDisplayer.DisplayString(sCookie, "sCookie");
    tarsDisplayer.DisplayInt(iTokenType, "iTokenType");
  }
}

/// Official `GetLivingInfoReq`: tId(0), lTopSid(1), lSubSid(2),
/// lPresenterUid(3), sTraceSource(4), sPassword(5), iRoomId(6),
/// iFreeFlowFlag(7).
class GetLivingInfoReq extends TarsStruct {
  HuyaUserId tId = HuyaUserId();
  int lTopSid = 0;
  int lSubSid = 0;
  int lPresenterUid = 0;
  String sTraceSource = "";
  String sPassword = "";
  int iRoomId = 0;
  int iFreeFlowFlag = 0;

  @override
  void readFrom(TarsInputStream tarsInputStream) {
    tId = tarsInputStream.read(tId, 0, false);
    lTopSid = tarsInputStream.read(lTopSid, 1, false);
    lSubSid = tarsInputStream.read(lSubSid, 2, false);
    lPresenterUid = tarsInputStream.read(lPresenterUid, 3, false);
    sTraceSource = tarsInputStream.read(sTraceSource, 4, false);
    sPassword = tarsInputStream.read(sPassword, 5, false);
    iRoomId = tarsInputStream.read(iRoomId, 6, false);
    iFreeFlowFlag = tarsInputStream.read(iFreeFlowFlag, 7, false);
  }

  @override
  void writeTo(TarsOutputStream tarsOutputStream) {
    tarsOutputStream.write(tId, 0);
    tarsOutputStream.write(lTopSid, 1);
    tarsOutputStream.write(lSubSid, 2);
    tarsOutputStream.write(lPresenterUid, 3);
    tarsOutputStream.write(sTraceSource, 4);
    tarsOutputStream.write(sPassword, 5);
    tarsOutputStream.write(iRoomId, 6);
    tarsOutputStream.write(iFreeFlowFlag, 7);
  }

  @override
  Object deepCopy() {
    return GetLivingInfoReq()
      ..tId = tId.deepCopy() as HuyaUserId
      ..lTopSid = lTopSid
      ..lSubSid = lSubSid
      ..lPresenterUid = lPresenterUid
      ..sTraceSource = sTraceSource
      ..sPassword = sPassword
      ..iRoomId = iRoomId
      ..iFreeFlowFlag = iFreeFlowFlag;
  }

  @override
  void displayAsString(StringBuffer sb, int level) {
    TarsDisplayer tarsDisplayer = TarsDisplayer(sb, level: level);
    tarsDisplayer.DisplayTarsStruct(tId, "tId");
    tarsDisplayer.DisplayInt(lTopSid, "lTopSid");
    tarsDisplayer.DisplayInt(lSubSid, "lSubSid");
    tarsDisplayer.DisplayInt(lPresenterUid, "lPresenterUid");
    tarsDisplayer.DisplayString(sTraceSource, "sTraceSource");
    tarsDisplayer.DisplayString(sPassword, "sPassword");
    tarsDisplayer.DisplayInt(iRoomId, "iRoomId");
    tarsDisplayer.DisplayInt(iFreeFlowFlag, "iFreeFlowFlag");
  }
}

class MessageUser extends TarsStruct {
  String sNick = "";
  String sAvatar = "";

  @override
  void readFrom(TarsInputStream tarsInputStream) {
    sNick = tarsInputStream.read(sNick, 1, false);
    sAvatar = tarsInputStream.read(sAvatar, 2, false);
  }

  @override
  void writeTo(TarsOutputStream tarsOutputStream) {
    tarsOutputStream.write(sNick, 1);
    tarsOutputStream.write(sAvatar, 2);
  }

  @override
  Object deepCopy() {
    return MessageUser()
      ..sNick = sNick
      ..sAvatar = sAvatar;
  }

  @override
  void displayAsString(StringBuffer sb, int level) {
    final ds = TarsDisplayer(sb, level: level);
    ds.DisplayString(sNick, "sNick");
    ds.DisplayString(sAvatar, "sAvatar");
  }
}

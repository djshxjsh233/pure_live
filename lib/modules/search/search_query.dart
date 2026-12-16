import 'package:pure_live/common/models/live_room.dart';
import 'package:pure_live/core/sites.dart';

/// How the user wants the input interpreted.
///
/// [smart] auto-detects room links / room numbers and otherwise searches by
/// keyword across streamer names and room titles. The other modes make the
/// intent explicit: exact room lookup, streamer-name match, or title match.
enum LiveSearchMode { smart, roomId, streamer, title }

/// A room reference extracted from a pasted live-room link.
class LiveRoomReference {
  const LiveRoomReference({required this.platform, required this.roomId});

  final String platform;
  final String roomId;
}

class LiveSearchQuery {
  const LiveSearchQuery._();

  static final RegExp _roomIdPattern = RegExp(r'^[A-Za-z0-9_-]{1,32}$');
  static final RegExp _numericPattern = RegExp(r'^\d{1,12}$');

  /// True when [input] looks like a bare room number/id rather than a keyword.
  /// Pure numbers are room numbers on every supported platform; short
  /// alphanumeric ids cover Huya profile rooms and Kuaishou ids.
  static bool looksLikeRoomId(String input) {
    final value = input.trim();
    if (value.isEmpty) return false;
    if (_numericPattern.hasMatch(value)) return true;
    // Require a digit so plain English streamer names stay keywords.
    return _roomIdPattern.hasMatch(value) && value.contains(RegExp(r'\d')) && !value.contains(' ');
  }

  /// Extract platform + room id from a pasted room link, or null.
  static LiveRoomReference? parseRoomLink(String input) {
    final value = input.trim();
    final uri = Uri.tryParse(value.contains('://') ? value : 'https://$value');
    if (uri == null || uri.host.isEmpty) return null;
    final host = uri.host.toLowerCase();
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    String? platform;
    String? roomId;
    if (host.endsWith('bilibili.com')) {
      platform = Sites.bilibiliSite;
      roomId = segments.isEmpty ? null : segments.first;
    } else if (host.endsWith('douyu.com')) {
      platform = Sites.douyuSite;
      roomId = segments.isEmpty ? null : segments.first;
    } else if (host.endsWith('huya.com')) {
      platform = Sites.huyaSite;
      roomId = segments.isEmpty ? null : segments.first;
    } else if (host.endsWith('douyin.com')) {
      platform = Sites.douyinSite;
      // live.douyin.com/<web_rid> or www.douyin.com/follow/live/<id>
      roomId = segments.isEmpty ? null : segments.last;
    } else if (host.endsWith('kuaishou.com')) {
      platform = Sites.kuaishouSite;
      // live.kuaishou.com/u/<id>
      roomId = segments.isEmpty ? null : segments.last;
    }
    if (platform == null || roomId == null || !_roomIdPattern.hasMatch(roomId)) return null;
    if (const {'search', 'live', 'u', 'follow', 'category', 'g', 'directory'}.contains(roomId)) return null;
    return LiveRoomReference(platform: platform, roomId: roomId);
  }

  static bool isRoomLink(String input) {
    final value = input.trim().toLowerCase();
    return value.contains('bilibili.com/') ||
        value.contains('douyu.com/') ||
        value.contains('huya.com/') ||
        value.contains('douyin.com/') ||
        value.contains('kuaishou.com/');
  }

  /// Relevance of [room] for [keyword] under [mode]; higher is better.
  /// Exact room-id match wins, then streamer-name, then title matches.
  static int relevance(LiveRoom room, String keyword, LiveSearchMode mode) {
    final query = keyword.trim().toLowerCase();
    if (query.isEmpty) return 0;
    final roomId = (room.roomId ?? '').trim().toLowerCase();
    final nick = (room.nick ?? '').trim().toLowerCase();
    final title = (room.title ?? '').trim().toLowerCase();
    var score = 0;
    if (roomId == query) score += 100;
    switch (mode) {
      case LiveSearchMode.streamer:
        if (nick == query) {
          score += 80;
        } else if (nick.startsWith(query)) {
          score += 60;
        } else if (nick.contains(query)) {
          score += 40;
        }
      case LiveSearchMode.title:
        if (title == query) {
          score += 80;
        } else if (title.startsWith(query)) {
          score += 60;
        } else if (title.contains(query)) {
          score += 40;
        }
      case LiveSearchMode.smart:
      case LiveSearchMode.roomId:
        if (nick == query) {
          score += 50;
        } else if (nick.contains(query)) {
          score += 30;
        }
        if (title.contains(query)) score += 20;
    }
    return score;
  }

  /// Whether [room] matches the explicit streamer/title intent. Rooms that
  /// do not match are dropped in those modes so results mean what the user
  /// asked for; if nothing matches the controller falls back to all results.
  static bool matchesMode(LiveRoom room, String keyword, LiveSearchMode mode) {
    final query = keyword.trim().toLowerCase();
    if (query.isEmpty) return true;
    return switch (mode) {
      LiveSearchMode.streamer => (room.nick ?? '').toLowerCase().contains(query),
      LiveSearchMode.title => (room.title ?? '').toLowerCase().contains(query),
      _ => true,
    };
  }
}

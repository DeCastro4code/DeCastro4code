import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Peer-to-peer voice/video calls. WebRTC encrypts all media in transit
/// with DTLS-SRTP automatically — that part you get "for free." What you
/// still own:
///   - Signaling (the SDP offer/answer + ICE candidate exchange) — route
///     this through Firestore/your server, but since it's just connection
///     metadata (not call content) it doesn't need Signal-level E2E,
///     though you can wrap it for extra safety.
///   - Restricting calls to added friends only — enforce this at the
///     signaling layer: reject offers from any userId without an
///     established CryptoService session.
///   - Screenshot/recording protection during calls — SecurityService's
///     global protection already covers the call screen since it's
///     applied app-wide.
class CallService {
  CallService._();
  static final CallService instance = CallService._();

  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;

  static const Map<String, dynamic> _iceServers = {
    'iceServers': [
      {'urls': 'stun:stun.l.google.com:19302'},
      // Add a TURN server for reliable NAT traversal in production —
      // STUN alone fails behind symmetric NATs / restrictive firewalls.
      // {
      //   'urls': 'turn:your-turn-server.com:3478',
      //   'username': 'user',
      //   'credential': 'pass',
      // },
    ],
  };

  Future<MediaStream> getLocalStream({bool video = true}) async {
    _localStream = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': video
          ? {'facingMode': 'user', 'width': 640, 'height': 480}
          : false,
    });
    return _localStream!;
  }

  /// Starts a call. [onIceCandidate] and the returned offer SDP should be
  /// sent to the friend via your signaling channel (Firestore doc, e.g.
  /// calls/{callId} with fields the friend listens to).
  Future<RTCSessionDescription> createOffer({
    required void Function(RTCIceCandidate) onIceCandidate,
    required void Function(MediaStream) onRemoteStream,
  }) async {
    _peerConnection = await createPeerConnection(_iceServers);

    _localStream?.getTracks().forEach((track) {
      _peerConnection!.addTrack(track, _localStream!);
    });

    _peerConnection!.onIceCandidate = (candidate) => onIceCandidate(candidate);
    _peerConnection!.onTrack = (event) {
      if (event.streams.isNotEmpty) onRemoteStream(event.streams[0]);
    };

    final offer = await _peerConnection!.createOffer();
    await _peerConnection!.setLocalDescription(offer);
    return offer;
  }

  Future<RTCSessionDescription> createAnswer({
    required RTCSessionDescription remoteOffer,
    required void Function(RTCIceCandidate) onIceCandidate,
    required void Function(MediaStream) onRemoteStream,
  }) async {
    _peerConnection = await createPeerConnection(_iceServers);

    _localStream?.getTracks().forEach((track) {
      _peerConnection!.addTrack(track, _localStream!);
    });

    _peerConnection!.onIceCandidate = (candidate) => onIceCandidate(candidate);
    _peerConnection!.onTrack = (event) {
      if (event.streams.isNotEmpty) onRemoteStream(event.streams[0]);
    };

    await _peerConnection!.setRemoteDescription(remoteOffer);
    final answer = await _peerConnection!.createAnswer();
    await _peerConnection!.setLocalDescription(answer);
    return answer;
  }

  Future<void> setRemoteAnswer(RTCSessionDescription answer) async {
    await _peerConnection?.setRemoteDescription(answer);
  }

  Future<void> addRemoteIceCandidate(RTCIceCandidate candidate) async {
    await _peerConnection?.addCandidate(candidate);
  }

  Future<void> hangUp() async {
    await _localStream?.dispose();
    await _peerConnection?.close();
    _peerConnection = null;
    _localStream = null;
  }
}

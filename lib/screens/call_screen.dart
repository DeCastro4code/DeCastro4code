import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/call_service.dart';
import '../services/firestore_service.dart';

/// Screenshot/recording protection is already active app-wide via
/// SecurityService.enableGlobalProtection() in main.dart, so this screen
/// is covered automatically — on Android, FLAG_SECURE blocks any capture
/// of the call video outright.
///
/// Signaling (offer/answer/ICE) travels through FirestoreService as plain
/// connection metadata — the actual audio/video is DTLS-SRTP encrypted
/// end-to-end by WebRTC itself, independent of what's visible here.
/// Calls are restricted to added friends: [contact] only reaches this
/// screen via an existing chat, which itself requires an established
/// Signal session (see add_friend_screen.dart).
class CallScreen extends StatefulWidget {
  final Contact contact;
  final bool video;
  /// Set when answering an incoming call — the callId the caller already
  /// created. Null when this device is the one placing the call.
  final String? incomingCallId;

  const CallScreen({
    super.key,
    required this.contact,
    required this.video,
    this.incomingCallId,
  });

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  final _localRenderer = RTCVideoRenderer();
  final _remoteRenderer = RTCVideoRenderer();
  bool _connecting = true;
  bool _ended = false;

  late final String _myUserId;
  late final String _callId;
  late final bool _isCaller;
  late final String _role; // 'caller' or 'callee'

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _callSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _remoteCandidatesSub;
  final Set<String> _seenCandidateIds = {};

  @override
  void initState() {
    super.initState();
    _myUserId = context.read<AuthService>().userId!;
    _isCaller = widget.incomingCallId == null;
    _callId = widget.incomingCallId ?? const Uuid().v4();
    _role = _isCaller ? 'caller' : 'callee';
    _setup();
  }

  Future<void> _setup() async {
    await _localRenderer.initialize();
    await _remoteRenderer.initialize();

    final localStream = await CallService.instance.getLocalStream(video: widget.video);
    _localRenderer.srcObject = localStream;

    // Listen for ICE candidates from the *other* party.
    final remoteRole = _isCaller ? 'callee' : 'caller';
    _remoteCandidatesSub = FirestoreService.instance
        .iceCandidatesStream(callId: _callId, role: remoteRole)
        .listen((snap) {
      for (final change in snap.docChanges) {
        if (change.type != DocumentChangeType.added) continue;
        if (_seenCandidateIds.contains(change.doc.id)) continue;
        _seenCandidateIds.add(change.doc.id);
        final data = change.doc.data();
        if (data == null) continue;
        CallService.instance.addRemoteIceCandidate(RTCIceCandidate(
          data['candidate'] as String,
          data['sdpMid'] as String?,
          data['sdpMLineIndex'] as int?,
        ));
      }
    });

    void onIceCandidate(RTCIceCandidate candidate) {
      FirestoreService.instance.addIceCandidate(
        callId: _callId,
        role: _role,
        candidate: {
          'candidate': candidate.candidate,
          'sdpMid': candidate.sdpMid,
          'sdpMLineIndex': candidate.sdpMLineIndex,
        },
      );
    }

    void onRemoteStream(MediaStream stream) {
      if (!mounted) return;
      setState(() {
        _remoteRenderer.srcObject = stream;
        _connecting = false;
      });
    }

    if (_isCaller) {
      final offer = await CallService.instance.createOffer(
        onIceCandidate: onIceCandidate,
        onRemoteStream: onRemoteStream,
      );
      await FirestoreService.instance.sendCallOffer(
        callId: _callId,
        callerId: _myUserId,
        calleeId: widget.contact.userId,
        offer: {'sdp': offer.sdp, 'type': offer.type},
        video: widget.video,
      );

      // Wait for the callee's answer.
      _callSub = FirestoreService.instance.callStream(_callId).listen((doc) async {
        final data = doc.data();
        if (data == null) return;
        if (data['status'] == 'ended' && !_ended) {
          _ended = true;
          if (mounted) Navigator.of(context).pop();
          return;
        }
        final answer = data['answer'] as Map<String, dynamic>?;
        if (answer != null) {
          await CallService.instance.setRemoteAnswer(
            RTCSessionDescription(answer['sdp'] as String, answer['type'] as String),
          );
        }
      });
    } else {
      // Callee: fetch the caller's offer once, answer it.
      final doc = await FirestoreService.instance.callStream(_callId).first;
      final data = doc.data();
      final offerMap = data?['offer'] as Map<String, dynamic>?;
      if (offerMap == null) {
        throw StateError('Call $_callId has no offer to answer.');
      }
      final remoteOffer = RTCSessionDescription(
        offerMap['sdp'] as String,
        offerMap['type'] as String,
      );

      final answer = await CallService.instance.createAnswer(
        remoteOffer: remoteOffer,
        onIceCandidate: onIceCandidate,
        onRemoteStream: onRemoteStream,
      );
      await FirestoreService.instance.sendCallAnswer(
        _callId,
        {'sdp': answer.sdp, 'type': answer.type},
      );

      _callSub = FirestoreService.instance.callStream(_callId).listen((doc) {
        final data = doc.data();
        if (data != null && data['status'] == 'ended' && !_ended) {
          _ended = true;
          if (mounted) Navigator.of(context).pop();
        }
      });
    }
  }

  Future<void> _hangUp() async {
    if (!_ended) {
      _ended = true;
      await FirestoreService.instance.endCall(_callId);
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _callSub?.cancel();
    _remoteCandidatesSub?.cancel();
    _localRenderer.dispose();
    _remoteRenderer.dispose();
    CallService.instance.hangUp();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: widget.video
                  ? RTCVideoView(_remoteRenderer, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)
                  : const Center(
                      child: Icon(Icons.person, size: 96, color: Colors.white54),
                    ),
            ),
            if (_connecting)
              const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: Colors.white),
                    SizedBox(height: 12),
                    Text('Connecting securely…', style: TextStyle(color: Colors.white)),
                  ],
                ),
              ),
            if (widget.video)
              Positioned(
                right: 16,
                top: 16,
                width: 110,
                height: 150,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: RTCVideoView(_localRenderer, mirror: true),
                ),
              ),
            Positioned(
              bottom: 32,
              left: 0,
              right: 0,
              child: Center(
                child: FloatingActionButton(
                  backgroundColor: Colors.red,
                  onPressed: _hangUp,
                  child: const Icon(Icons.call_end),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

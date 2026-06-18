import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:math';

import 'package:flutter/material.dart';
import 'excrise_screens.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:record/record.dart';
import 'package:dio/dio.dart';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

class StrawberryScreen extends StatefulWidget {
  const StrawberryScreen({super.key});

  @override
  State<StrawberryScreen> createState() => _StrawberryScreenState();
}

class _StrawberryScreenState extends State<StrawberryScreen> {
  final FlutterTts tts = FlutterTts();
  final AudioRecorder recorder = AudioRecorder();

  StreamSubscription<Uint8List>? recordingSubscription;

  final List<int> pcmAudioBytes = [];

  Uint8List? recordedWavBytes;

  bool isRecording = false;
  bool isUploading = false;

  bool showCelebration = false;
  String celebrationText = "";

  String statusText = "Press Play Sound";

  static const int apiChildId = 1;
  static const int apiContentItemId = 11;

  Future<void> speakStrawberry() async {
    await tts.setLanguage("en-US");
    await tts.setSpeechRate(0.5);
    await tts.setPitch(1.0);
    await tts.speak("Strawberry");
  }

  Future<void> startRecording() async {
    final hasPermission = await recorder.hasPermission();

    if (!hasPermission) {
      showMessage("Microphone permission denied");
      return;
    }

    pcmAudioBytes.clear();
    recordedWavBytes = null;

    final stream = await recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 16000,
        numChannels: 1,
        autoGain: true,
        echoCancel: true,
        noiseSuppress: true,
      ),
    );

    recordingSubscription = stream.listen((data) {
      pcmAudioBytes.addAll(data);
    });

    setState(() {
      isRecording = true;
      statusText = "Listening... say Strawberry";
    });

    debugPrint("Recording Started");
  }

  Future<void> stopRecording() async {
    if (!isRecording) return;

    await recorder.stop();
    await recordingSubscription?.cancel();
    recordingSubscription = null;

    if (pcmAudioBytes.isEmpty) {
      setState(() {
        isRecording = false;
        statusText = "No audio recorded";
      });

      showMessage("No audio recorded");
      return;
    }

    recordedWavBytes = buildWavFile(
      pcmData: Uint8List.fromList(pcmAudioBytes),
      sampleRate: 16000,
      numChannels: 1,
      bitsPerSample: 16,
    );

    setState(() {
      isRecording = false;
      statusText = "Sending...";
    });

    debugPrint("Recording Stopped");
    debugPrint("WAV bytes length: ${recordedWavBytes!.length}");
  }

  Future<void> uploadAudio() async {
    if (recordedWavBytes == null) {
      showMessage("Please record audio first");
      return;
    }

    try {
      setState(() {
        isUploading = true;
        statusText = "Uploading to API...";
      });

      final user = FirebaseAuth.instance.currentUser;

      if (user == null) {
        throw Exception("No logged-in user found");
      }

      final dio = Dio();

      final formData = FormData.fromMap({
        "ChildId": apiChildId,
        "ContentItemId": apiContentItemId,
        "File": MultipartFile.fromBytes(
          recordedWavBytes!,
          filename: "strawberry.wav",
        ),
      });

      final response = await dio.post(
        "http://10.0.2.2:5210/api/Attempts",
        data: formData,
      );

      debugPrint("API Response: ${response.data}");

      final dynamic responseData = response.data;

      Map<String, dynamic> data;

      if (responseData is String) {
        data = jsonDecode(responseData) as Map<String, dynamic>;
      } else {
        data = Map<String, dynamic>.from(responseData as Map);
      }

      final num similarityValue = data["similarity"] ?? 0;
      final int accuracy = similarityValue.round();

      final bool success = data["success"] == true;
      final String recognizedText = data["recognizedText"]?.toString() ?? "";

      final userRef =
          FirebaseFirestore.instance.collection("users").doc(user.uid);

      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final snapshot = await transaction.get(userRef);

        final Map<String, dynamic> userData =
            snapshot.data() as Map<String, dynamic>? ?? {};

        final int oldTotal =
            (userData["currentPronunciationTotal"] ?? 0) as int;

        final int oldCount =
            (userData["currentPronunciationCount"] ?? 0) as int;

        final int newTotal = oldTotal + accuracy;
        final int newCount = oldCount + 1;

        final int averageAccuracy = (newTotal / newCount).round();

        transaction.set(userRef, {
          "pronunciationAccuracy": averageAccuracy,
          "currentPronunciationAccuracy": averageAccuracy,
          "currentPronunciationTotal": newTotal,
          "currentPronunciationCount": newCount,
        }, SetOptions(merge: true));
      });

      if (!mounted) return;

      setState(() {
        statusText = "Recognized: $recognizedText\nAccuracy: $accuracy%";
      });

      showMessage(
        success ? "Good pronunciation: $accuracy%" : "Try again: $accuracy%",
      );

      if (success) {
        await showSuccessFeedback();
      }
    } catch (e) {
      debugPrint("Upload Error: $e");

      String errorMessage = e.toString();

      if (e is DioException) {
        debugPrint("API Error Status Code: ${e.response?.statusCode}");
        debugPrint("API Error Response: ${e.response?.data}");

        errorMessage =
            e.response?.data?.toString() ?? e.message ?? e.toString();
      }

      if (!mounted) return;

      setState(() {
        statusText = "Upload failed: $errorMessage";
      });

      showMessage("API Error: $errorMessage");
    } finally {
      if (mounted) {
        setState(() {
          isUploading = false;
        });
      }
    }
  }

  Future<void> sayIt() async {
    if (isRecording || isUploading) return;

    try {
      await startRecording();

      await Future.delayed(const Duration(seconds: 4));

      await stopRecording();

      if (recordedWavBytes != null) {
        await uploadAudio();
      }
    } catch (e) {
      debugPrint("Say It Error: $e");

      if (!mounted) return;

      setState(() {
        statusText = "Something went wrong";
      });

      showMessage("Error: $e");
    }
  }

  Future<void> showSuccessFeedback() async {
    final List<Map<String, String>> encouragements = [
      {
        "text": "🎉 Great job!",
        "speech": "Great job",
      },
      {
        "text": "⭐ Well done!",
        "speech": "Well done",
      },
    ];

    final Map<String, String> selected =
        encouragements[Random().nextInt(encouragements.length)];

    if (!mounted) return;

    setState(() {
      showCelebration = true;
      celebrationText = selected["text"] ?? "";
    });

    await tts.setLanguage("en-US");
    await tts.setSpeechRate(0.45);
    await tts.setPitch(1.0);
    await tts.speak(selected["speech"] ?? "Well done");

    await Future.delayed(const Duration(seconds: 2));

    if (!mounted) return;

    setState(() {
      showCelebration = false;
    });
  }

  Uint8List buildWavFile({
    required Uint8List pcmData,
    required int sampleRate,
    required int numChannels,
    required int bitsPerSample,
  }) {
    final int byteRate = sampleRate * numChannels * bitsPerSample ~/ 8;
    final int blockAlign = numChannels * bitsPerSample ~/ 8;
    final int dataSize = pcmData.length;
    final int chunkSize = 36 + dataSize;

    final bytes = BytesBuilder();

    void writeString(String value) {
      bytes.add(ascii.encode(value));
    }

    void writeUint16(int value) {
      final data = ByteData(2);
      data.setUint16(0, value, Endian.little);
      bytes.add(data.buffer.asUint8List());
    }

    void writeUint32(int value) {
      final data = ByteData(4);
      data.setUint32(0, value, Endian.little);
      bytes.add(data.buffer.asUint8List());
    }

    writeString("RIFF");
    writeUint32(chunkSize);
    writeString("WAVE");

    writeString("fmt ");
    writeUint32(16);
    writeUint16(1);
    writeUint16(numChannels);
    writeUint32(sampleRate);
    writeUint32(byteRate);
    writeUint16(blockAlign);
    writeUint16(bitsPerSample);

    writeString("data");
    writeUint32(dataSize);
    bytes.add(pcmData);

    return bytes.toBytes();
  }

  void showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  void dispose() {
    tts.stop();
    recorder.dispose();
    recordingSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 20.0,
              vertical: 20.0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const SizedBox(height: 20),

                ElevatedButton(
                  onPressed: () {
                    // لو عايزة الصورة كمان تنطق Strawberry اكتبي هنا: speakStrawberry();
                  },
                  style: ElevatedButton.styleFrom(
                    padding: EdgeInsets.zero,
                    backgroundColor: Colors.transparent,
                    shadowColor: Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.asset(
                      'assets/images/strawberry.jpg',
                      width: 280,
                      height: 280,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) {
                        return Container(
                          width: 280,
                          height: 280,
                          color: Colors.grey[300],
                          child: const Icon(Icons.image, size: 80),
                        );
                      },
                    ),
                  ),
                ),

                const SizedBox(height: 30),

                TextButton(
                  onPressed: () {
                    // لو عايزة الكلمة كمان تنطق Strawberry اكتبي هنا: speakStrawberry();
                  },
                  child: const Text(
                    'The Strawberry',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: Colors.black,
                    ),
                  ),
                ),

                const SizedBox(height: 10),

                Text(
                  statusText,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 14,
                    color: Colors.grey,
                  ),
                ),

                const SizedBox(height: 12),

                if (showCelebration)
                  Text(
                    celebrationText,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF2E9CCA),
                    ),
                  ),

                const SizedBox(height: 20),

                SizedBox(
                  width: 250,
                  height: 55,
                  child: ElevatedButton(
                    onPressed: speakStrawberry,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF6FB8C7),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                      elevation: 2,
                    ),
                    child: const Text(
                      'Play sound',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 8),

                SizedBox(
                  width: 250,
                  height: 55,
                  child: ElevatedButton(
                    onPressed: (isRecording || isUploading) ? null : sayIt,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF2E9CCA),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                      elevation: 2,
                    ),
                    child: Text(
                      isRecording
                          ? 'Listening...'
                          : isUploading
                              ? 'Sending...'
                              : '🎤 Say it',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 30),

                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    SizedBox(
                      width: 100,
                      height: 40,
                      child: ElevatedButton(
                        onPressed: () {
                          Navigator.pop(context);
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2E9CCA),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                          elevation: 2,
                        ),
                        child: const Text(
                          'Back',
                          style: TextStyle(
                            fontSize: 16,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),

                    SizedBox(
                      width: 100,
                      height: 40,
                      child: ElevatedButton(
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) => const ExercisesScreen(),
                            ),
                          );
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2E9CCA),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                          elevation: 2,
                        ),
                        child: const Text(
                          'Next',
                          style: TextStyle(
                            fontSize: 16,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
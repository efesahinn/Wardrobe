import 'dart:io';

import 'package:image_picker/image_picker.dart';

typedef PickClothingImage = Future<String?> Function();

Future<String?> pickGalleryImage() => _pickImage(ImageSource.gallery);

Future<String?> takeCameraPhoto() => _pickImage(ImageSource.camera);

Future<String?> retrieveLostClothingPhoto() async {
  if (!Platform.isAndroid) return null;

  final response = await ImagePicker().retrieveLostData();
  final error = response.exception;
  if (error != null) throw error;
  return response.file?.path;
}

Future<String?> _pickImage(ImageSource source) async {
  final image = await ImagePicker().pickImage(
    source: source,
    maxWidth: 1600,
    maxHeight: 1600,
    requestFullMetadata: false,
  );
  return image?.path;
}

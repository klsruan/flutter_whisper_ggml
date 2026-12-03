Pod::Spec.new do |s|
  s.name             = 'flutter_whisper_ggml'
  s.version          = '0.2.1'
  s.summary          = 'Offline speech recognition powered by whisper.cpp.'
  s.description      = <<-DESC
Flutter FFI bindings for the bundled whisper.cpp runtime.
                       DESC
  s.homepage         = 'https://github.com/klsruan/flutter_whisper_ggml'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Ruan Dias' => 'kleriston010@gmail.com' }
  s.source           = { :path => '.' }
  s.vendored_frameworks = 'flutter_whisper_ggml_native.xcframework'
  s.dependency 'FlutterMacOS'
  s.platform         = :osx, '10.15'
  s.static_framework = true
  s.frameworks       = 'Accelerate', 'Foundation', 'Metal', 'MetalKit'
  s.libraries        = 'c++'
  # Keep the bridge available to Dart's DynamicLibrary.process().
  s.user_target_xcconfig = {
    'OTHER_LDFLAGS' => '$(inherited) -Wl,-u,_fw_create -Wl,-u,_fw_decode_mp3 -Wl,-u,_fw_free_mp3 -Wl,-export_dynamic'
  }
  s.resource_bundles = {
    'flutter_whisper_privacy' => ['Resources/PrivacyInfo.xcprivacy']
  }
end

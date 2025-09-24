import SwiftUI
import AVFoundation
import Combine
import Photos

struct ContentView: View {
    @StateObject private var cameraManager = CameraManager()
    
    var body: some View {
        VStack {
            ZStack {
                #if targetEnvironment(simulator)
                Color.black
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(
                        Text("Camera not supported in simulator. Please test on a physical device.")
                            .foregroundColor(.white)
                            .padding()
                            .background(Color.gray.opacity(0.7))
                            .cornerRadius(10)
                    )
                #else
                CameraPreview(session: cameraManager.session)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
                
                if cameraManager.isRecording {
                    Text("Recording...")
                        .foregroundColor(.red)
                        .font(.title)
                        .padding()
                        .background(Color.black.opacity(0.7))
                        .cornerRadius(10)
                }
                
                if !cameraManager.isCameraReady {
                    Text("Camera not available. Please check permissions.")
                        .foregroundColor(.white)
                        .padding()
                        .background(Color.red.opacity(0.7))
                        .cornerRadius(10)
                }
                #endif
            }
            
            Button(action: {
                if cameraManager.isRecording {
                    cameraManager.stopRecording()
                } else {
                    cameraManager.startRecording()
                }
            }) {
                Text(cameraManager.isRecording ? "Stop Recording" : "Start Recording")
                    .font(.title2)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(cameraManager.isCameraReady ? (cameraManager.isRecording ? Color.red : Color.green) : Color.gray)
                    .foregroundColor(.white)
                    .cornerRadius(10)
            }
            .disabled(!cameraManager.isCameraReady)
            .padding()
        }
        .onAppear {
            cameraManager.checkPermissions()
            cameraManager.checkForUnsavedVideos() // Check for unsaved videos on launch
        }
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    
    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        let previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.videoGravity = .resizeAspectFill
        previewLayer.frame = view.bounds
        view.layer.addSublayer(previewLayer)
        return view
    }
    
    func updateUIView(_ uiView: UIView, context: Context) {
        if let layer = uiView.layer.sublayers?.first as? AVCaptureVideoPreviewLayer {
            layer.frame = uiView.bounds
        }
    }
}

class CameraManager: NSObject, ObservableObject {
    @Published var isRecording = false
    @Published var isCameraReady = false
    let objectWillChange = PassthroughSubject<Void, Never>()
    let session = AVCaptureSession()
    private var movieOutput = AVCaptureMovieFileOutput()
    private var outputURL: URL?
    
    override init() {
        super.init()
    }
    
    func checkPermissions() {
        #if targetEnvironment(simulator)
        DispatchQueue.main.async {
            self.isCameraReady = false
            self.objectWillChange.send()
            print("Camera not supported in simulator")
        }
        #else
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            setupCameraAndStartSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    if granted {
                        self.setupCameraAndStartSession()
                    } else {
                        self.isCameraReady = false
                        self.objectWillChange.send()
                        print("Camera access denied")
                    }
                }
            }
        default:
            DispatchQueue.main.async {
                self.isCameraReady = false
                self.objectWillChange.send()
                print("Camera access denied")
            }
        }
        #endif
    }
    
    private func setupCameraAndStartSession() {
        session.beginConfiguration()
        
        guard let videoDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let videoInput = try? AVCaptureDeviceInput(device: videoDevice) else {
            print("Failed to setup camera input")
            session.commitConfiguration()
            DispatchQueue.main.async {
                self.isCameraReady = false
                self.objectWillChange.send()
            }
            return
        }
        
        if session.canAddInput(videoInput) {
            session.addInput(videoInput)
        } else {
            print("Failed to add camera input")
            session.commitConfiguration()
            DispatchQueue.main.async {
                self.isCameraReady = false
                self.objectWillChange.send()
            }
            return
        }
        
        if session.canAddOutput(movieOutput) {
            session.addOutput(movieOutput)
        } else {
            print("Failed to add movie output")
            session.commitConfiguration()
            DispatchQueue.main.async {
                self.isCameraReady = false
                self.objectWillChange.send()
            }
            return
        }
        
        session.sessionPreset = .high
        session.commitConfiguration()
        
        DispatchQueue.global(qos: .userInitiated).async {
            self.session.startRunning()
            DispatchQueue.main.async {
                self.isCameraReady = self.session.isRunning
                self.objectWillChange.send()
            }
        }
    }
    
    func startRecording() {
        guard !isRecording, isCameraReady, session.isRunning else {
            print("Cannot start recording: Camera not ready or session not running")
            return
        }
        
        let tempDir = FileManager.default.temporaryDirectory
        let fileName = UUID().uuidString + ".mp4"
        outputURL = tempDir.appendingPathComponent(fileName)
        
        // Store outputURL in UserDefaults
        UserDefaults.standard.set(outputURL?.absoluteString, forKey: "lastRecordingURL")
        
        movieOutput.startRecording(to: outputURL!, recordingDelegate: self)
        isRecording = true
        objectWillChange.send()
    }
    
    func stopRecording() {
        guard isRecording else { return }
        movieOutput.stopRecording()
        isRecording = false
        objectWillChange.send()
    }
    
    func checkForUnsavedVideos() {
        // Check for a previously stored recording URL
        if let urlString = UserDefaults.standard.string(forKey: "lastRecordingURL"),
           let url = URL(string: urlString) {
            // Verify if the file exists
            if FileManager.default.fileExists(atPath: url.path) {
                print("Found unsaved video at: \(url)")
                // Attempt to save to Photos
                saveVideoToPhotos(url: url)
            } else {
                print("No file found at: \(url)")
                // Clear stale URL
                UserDefaults.standard.removeObject(forKey: "lastRecordingURL")
            }
        }
        
        // Optional: Enumerate all .mp4 files in the temporary directory
        do {
            let tempDir = FileManager.default.temporaryDirectory
            let files = try FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)
            let mp4Files = files.filter { $0.pathExtension == "mp4" }
            if !mp4Files.isEmpty {
                print("Found temporary MP4 files: \(mp4Files)")
                // Optionally save all valid files to Photos
                for fileURL in mp4Files {
                    saveVideoToPhotos(url: fileURL)
                }
            }
        } catch {
            print("Error checking temporary directory: \(error)")
        }
    }
    
    private func saveVideoToPhotos(url: URL) {
        PHPhotoLibrary.requestAuthorization { status in
            if status == .authorized {
                PHPhotoLibrary.shared().performChanges({
                    PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
                }) { success, error in
                    if success {
                        print("Recovered video saved to Photos: \(url)")
                        // Remove the temporary file after saving
                        try? FileManager.default.removeItem(at: url)
                        // Clear stored URL
                        UserDefaults.standard.removeObject(forKey: "lastRecordingURL")
                    } else if let error = error {
                        print("Error saving recovered video: \(error)")
                    }
                }
            } else {
                print("Photo library access denied")
            }
        }
    }
}

extension CameraManager: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        if let error = error {
            print("Recording error: \(error)")
            return
        }
        
        // Save to Photos
        PHPhotoLibrary.shared().performChanges({
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: outputFileURL, options: nil)
        }) { success, error in
            if success {
                print("Video saved to Photos")
                // Remove the temporary file after saving
                try? FileManager.default.removeItem(at: outputFileURL)
                // Clear stored URL
                UserDefaults.standard.removeObject(forKey: "lastRecordingURL")
            } else if let error = error {
                print("Error saving video: \(error)")
            }
        }
    }
}

#Preview {
    ContentView()
}

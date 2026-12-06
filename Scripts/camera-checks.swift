import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main struct Checks {
    private static func makeTestCGImage(width: Int = 32, height: Int = 24, r: CGFloat, g: CGFloat, b: CGFloat) -> CGImage {
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: r, green: g, blue: b, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    private static func makeJPEG(exifDate: String, r: CGFloat, g: CGFloat, b: CGFloat) -> Data {
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        let img = makeTestCGImage(r: r, g: g, b: b)
        CGImageDestinationAddImage(
            dest, img,
            [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: exifDate]] as CFDictionary)
        precondition(CGImageDestinationFinalize(dest))
        return data as Data
    }

    @MainActor static func main() async throws {
        let rootProject = URL(fileURLWithPath: CommandLine.arguments[1])
        let modelDir = rootProject.appendingPathComponent("SpektraCam/Resources/ModelData")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(
            "SpektraCam-CameraChecks-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let libRoot = temp.appendingPathComponent("Lib")
        let libCache = temp.appendingPathComponent("Cache")
        let library = try PhotoLibrary(root: libRoot, cache: libCache, modelDirectory: modelDir)

        // 1. Future-dated EXIF photo imported earlier vs newly added capture.
        let futureURL = temp.appendingPathComponent("future.jpg")
        try makeJPEG(exifDate: "2099:01:01 12:00:00", r: 0.9, g: 0.1, b: 0.1).write(to: futureURL)
        let futurePhoto = try await library.importPhoto(futureURL)
        try await Task.sleep(for: .milliseconds(25))
        let newURL = temp.appendingPathComponent("recent.jpg")
        try makeJPEG(exifDate: "2020:06:15 12:34:56", r: 0.1, g: 0.8, b: 0.2).write(to: newURL)
        let newPhoto = try await library.importPhoto(newURL)
        precondition(
            futurePhoto.date > newPhoto.date && newPhoto.importedAt > futurePhoto.importedAt,
            "Test fixture dates did not exercise future-dated EXIF vs newer import")
        precondition(
            library.latestAddedPhoto?.id == newPhoto.id,
            "latestAddedPhoto picked future-dated photo \(String(describing: library.latestAddedPhoto?.id)) over newest import \(newPhoto.id)")

        // 2. CameraThumbnailCoordinator token lifecycle: exposure -> still preview -> commit,
        //    no provisional overwrite after exact still, out-of-order burst isolation, write failure revert.
        var coordinator = CameraThumbnailCoordinator()
        let t1 = coordinator.issueToken(format: .heic, highResolution: false, standardMegapixels: 12, flash: false)
        let t2 = coordinator.issueToken(format: .proRAW, highResolution: false, standardMegapixels: 12, flash: false)
        precondition(t2.sequence > t1.sequence)

        let prov1 = makeTestCGImage(r: 0.2, g: 0.3, b: 0.8)
        let still1 = makeTestCGImage(r: 0.3, g: 0.4, b: 0.9)
        let prov2 = makeTestCGImage(r: 0.8, g: 0.7, b: 0.1)

        // Exposure sets provisional pending state; late nil/other provisional frame cannot clobber exact still.
        coordinator.didExpose(token: t1, provisionalFrame: prov1)
        if case .pending(let tok, let img, let isProv) = coordinator.buttonState {
            precondition(tok.id == t1.id && img === prov1 && isProv)
        } else { preconditionFailure("t1 exposure did not enter pending provisional") }

        coordinator.didReceiveStillPreview(token: t1, image: still1)
        if case .pending(let tok, let img, let isProv) = coordinator.buttonState {
            precondition(tok.id == t1.id && img === still1 && !isProv)
        } else { preconditionFailure("t1 still preview did not upgrade pending") }

        // A delayed provisional callback for t1 must NEVER revert isProvisional back to true.
        coordinator.didExpose(token: t1, provisionalFrame: prov1)
        if case .pending(_, let img, let isProv) = coordinator.buttonState {
            precondition(img === still1 && !isProv, "Delayed provisional frame downgraded exact still preview")
        } else { preconditionFailure("Unexpected buttonState after late provisional") }

        let fakeURL1 = temp.appendingPathComponent("shot1.heic")
        let dims = CMVideoDimensions(width: 120, height: 90)
        coordinator.didStoreToInbox(
            result: .init(
                token: t1,
                url: fakeURL1,
                requestedDimensions: dims,
                resolvedDimensions: dims,
                deliveredWidth: 120,
                deliveredHeight: 90,
                thumbnail: still1,
                exposureMs: 1,
                serializationMs: 1,
                writeMs: 1))
        let committed1 = coordinator.didRecoverImports([fakeURL1.standardizedFileURL: newPhoto])
        precondition(committed1?.id == newPhoto.id)
        if case .committed(let tok, let photo, let img) = coordinator.buttonState {
            precondition(tok.id == t1.id && photo.id == newPhoto.id && img === still1)
        } else { preconditionFailure("t1 recovery did not commit") }

        // Rapid burst: expose t2 BEFORE late t1 callbacks; late t1 cannot hijack t2!
        coordinator.didExpose(token: t2, provisionalFrame: prov2)
        coordinator.didReceiveStillPreview(token: t1, image: prov1)
        if case .pending(let tok, let img, let isProv) = coordinator.buttonState {
            precondition(tok.id == t2.id && img === prov2 && isProv, "Older token t1 overwrote active t2")
        } else { preconditionFailure("Expected t2 to stay pending") }

        // Failed write on active token t2 sets hasFailedSave and reverts cleanly to last committed (t1/newPhoto).
        coordinator.didFailWrite(for: t2)
        precondition(coordinator.hasFailedSave, "didFailWrite did not set hasFailedSave")
        if case .committed(let tok, let photo, _) = coordinator.buttonState {
            precondition(tok.id == t1.id && photo.id == newPhoto.id, "Failed t2 did not revert to lastCommitted t1")
        } else { preconditionFailure("Failed t2 did not revert buttonState to lastCommitted") }

        // Next exposure clears hasFailedSave.
        let t3 = coordinator.issueToken(format: .heic, highResolution: false, standardMegapixels: 12, flash: false)
        coordinator.didExpose(token: t3, provisionalFrame: nil)
        precondition(!coordinator.hasFailedSave, "Next exposure did not clear hasFailedSave")

        // Failed write when nothing was ever committed falls back to `.library`.
        var freshCoord = CameraThumbnailCoordinator()
        let tf = freshCoord.issueToken(format: .heic, highResolution: false, standardMegapixels: 12, flash: false)
        freshCoord.didExpose(token: tf, provisionalFrame: prov1)
        freshCoord.didFailWrite(for: tf)
        precondition(freshCoord.hasFailedSave)
        if case .library = freshCoord.buttonState {} else { preconditionFailure("Uncommitted failure did not revert to .library") }

        // 3. LibraryImages.cameraThumbnail must bypass paused ImageRequestPool (Camera over Develop).
        let pauseOwner = UUID()
        await library.images.beginEditing(owner: pauseOwner)
        await library.images.discardMemory()
        let bypassed = try await library.images.cameraThumbnail(newPhoto)
        precondition(bypassed.width > 0 && bypassed.height > 0, "cameraThumbnail returned empty image while requests paused")
        await library.images.endEditing(owner: pauseOwner)

        // 4. Deleting a committed shot removes it from Camera's buttonState & lastCommitted.
        try await library.delete([newPhoto.id])
        coordinator.pruneInactivePhotos { library.photo($0) != nil }
        if case .committed(_, let committedPhoto, _) = coordinator.buttonState {
            precondition(committedPhoto.id != newPhoto.id, "Deleted photo remained in Camera thumbnail")
        }
        precondition(coordinator.lastCommitted?.photo.id != newPhoto.id, "Deleted photo remained in lastCommitted")

        // 5. CameraModel lifecycle & shutter readiness resilience:
        //    Simulator has no physical camera (`state == .unavailable`), and rapid active/inactive/close
        //    transitions must reconcile deterministically without hanging or leaving `canCapture` true.
        let model = CameraModel(library: library)
        let monitorTask = Task { await model.monitor() }
        let readingsTask = Task { await model.monitorReadings() }
        await model.setActive(false)
        precondition(model.state == .paused && !model.canCapture)
        await model.setActive(true)
        precondition(model.state == .unavailable && !model.canCapture)
        // Momentary readiness transitions should not request shutter dimming when otherwise active,
        // while `.sessionNotRunning` / `.unavailable` does dim.
        precondition(model.dimsDisabledShutter, "Unavailable camera should dim disabled shutter")
        await model.close()
        monitorTask.cancel()
        readingsTask.cancel()
        precondition(model.state == .paused && !model.canCapture)

        // 6. Exposure readout must never render impossible ƒ0.0 when aperture is unknown/0,
        //    and CameraReadinessBridge tracks current readiness synchronously.
        var zeroReading = CameraReadings()
        zeroReading.aperture = 0
        zeroReading.seconds = 1.0 / 125.0
        let unknownLine = CameraExposureReadout.primaryLine(zeroReading)
        precondition(
            unknownLine == "ƒ— | 1/125 s" && !unknownLine.contains("0.0"),
            "Zero aperture rendered invalid readout: \(unknownLine)")
        var validReading = CameraReadings()
        validReading.aperture = 1.78
        validReading.seconds = 1.0 / 4000.0
        let validLine = CameraExposureReadout.primaryLine(validReading)
        precondition(validLine == "ƒ1.8 | 1/4000 s", "Unexpected valid readout: \(validLine)")
        let bridge = CameraReadinessBridge(output: AVCapturePhotoOutput())
        precondition(bridge.currentReadiness == .sessionNotRunning)

        // 7. RAW delivered dimensions must use pixelBuffer / resolved rawPhotoDimensions, never
        //    the 1080×810 (~0.87 MP -> "Saved at 1 MP") IFD0 embedded thumbnail, while non-RAW
        //    still honors encodedHeaderDimensions.
        let thumbDims = (width: 1080, height: 810)
        let dims48MP = CMVideoDimensions(width: 8064, height: 6048)
        let dims12MP = CMVideoDimensions(width: 4032, height: 3024)
        let raw48 = CameraService.deliveredDimensions(
            isRAW: true,
            pixelBufferDimensions: dims48MP,
            resolvedDimensions: dims48MP,
            encodedHeaderDimensions: thumbDims)
        precondition(
            raw48.width == 8064 && raw48.height == 6048
                && CameraService.nominalMegapixels(CMVideoDimensions(width: Int32(raw48.width), height: Int32(raw48.height))) == 48,
            "RAW 48 MP capture fell back to IFD0 thumbnail: \(raw48)")
        let rawBinned12 = CameraService.deliveredDimensions(
            isRAW: true,
            pixelBufferDimensions: CMVideoDimensions(width: 0, height: 0),
            resolvedDimensions: dims12MP,
            encodedHeaderDimensions: thumbDims)
        precondition(
            rawBinned12.width == 4032 && rawBinned12.height == 3024
                && CameraService.nominalMegapixels(CMVideoDimensions(width: Int32(rawBinned12.width), height: Int32(rawBinned12.height))) == 12,
            "ISP-binned 12 MP RAW reported wrong size (e.g. 1 MP thumbnail): \(rawBinned12)")
        let heic12 = CameraService.deliveredDimensions(
            isRAW: false,
            pixelBufferDimensions: CMVideoDimensions(width: 0, height: 0),
            resolvedDimensions: dims48MP,
            encodedHeaderDimensions: (4032, 3024))
        precondition(heic12.width == 4032 && heic12.height == 3024, "HEIC ignored encoded header dimensions: \(heic12)")

        // 8. Camera EV bias persistence & hardware clamping across lens switches,
        //    plus capture quality prioritization policy (full .quality for ProRAW/HEIC/JPEG, .speed for Bayer RAW).
        precondition(abs(CameraService.clampedExposureBias(1.3, min: -2, max: 2) - 1.3) < 1e-5)
        precondition(abs(CameraService.clampedExposureBias(3.5, min: -2, max: 2) - 2.0) < 1e-5)
        precondition(abs(CameraService.clampedExposureBias(-2.5, min: -1.5, max: 2) - (-1.5)) < 1e-5)
        precondition(
            CameraService.desiredQualityPrioritization(for: .proRAW) == .quality
                && CameraService.desiredQualityPrioritization(for: .heic) == .quality
                && CameraService.desiredQualityPrioritization(for: .jpeg) == .quality
                && CameraService.desiredQualityPrioritization(for: .bayerRAW) == .speed,
            "ProRAW/HEIC/JPEG must request .quality prioritization for full night/low-light fusion")

        // 8b. EZ Apply Darkroom one-time migration upgrades stale false values to true while preserving future toggles.
        let suiteName = "SpektraCam.CameraChecks.\(UUID().uuidString)"
        if let isolated = UserDefaults(suiteName: suiteName) {
            defer { isolated.removePersistentDomain(forName: suiteName) }
            isolated.set(false, forKey: CameraEZSettings.applyDarkroomKey)
            CameraEZSettings.registerDefaults(in: isolated)
            precondition(
                isolated.object(forKey: CameraEZSettings.applyDarkroomKey) as? Bool ?? true,
                "First-run v2 migration must reset stale false ezApplyDarkroom to default true")
            precondition(
                isolated.bool(forKey: CameraEZSettings.applyDarkroomMigratedKey),
                "Migration sentinel was not persisted")
            isolated.set(false, forKey: CameraEZSettings.applyDarkroomKey)
            var didChangeCount = 0
            let token = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification, object: isolated, queue: nil
            ) { _ in
                didChangeCount += 1
            }
            defer { NotificationCenter.default.removeObserver(token) }
            CameraEZSettings.registerDefaults(in: isolated)
            precondition(
                didChangeCount == 0,
                "Repeated registerDefaults(in:) must not post UserDefaults.didChangeNotification (got \(didChangeCount))")
            precondition(
                isolated.object(forKey: CameraEZSettings.applyDarkroomKey) as? Bool == false,
                "Subsequent user toggle to false must be preserved after migration")
        }

        // 9. Camera EZ Mode recipe construction (As-Shot camera, independent Apply Frame & Apply Darkroom toggles, brightlines).
        var autoboyRecipe = EditRecipe()
        autoboyRecipe.look.enabled = true
        autoboyRecipe.filmID = "kodak_ultramax_400"
        autoboyRecipe.printID = "kodak_portra_endura"
        var autoboyEdge = FilmEdgeLayout.newDefault()
        autoboyEdge.setFrameChoice(.film35Full)
        autoboyRecipe.filmEdgeLayout = autoboyEdge
        autoboyRecipe.crop.setAspect(.threeTwo, imageAspect: 4.0 / 3.0)
        var autoboyDB = DateBackConfig()
        autoboyDB.enabled = true
        autoboyDB.content = .yyMMDD
        autoboyRecipe.dateBack = autoboyDB
        let autoboy = try Formula(
            name: "Autoboy '98 QD", parts: [.look, .frame, .darkroom], from: autoboyRecipe, luts: [])

        var xpanRecipe = EditRecipe()
        xpanRecipe.look.enabled = true
        xpanRecipe.filmID = "kodak_vision3_250d"
        xpanRecipe.crop.setAspect(.panorama135, imageAspect: 4.0 / 3.0)
        let xpanBorderless = try Formula(
            name: "XPan Borderless", parts: [.look, .frame], from: xpanRecipe, luts: [])

        var portraRecipe = EditRecipe()
        portraRecipe.look.enabled = true
        portraRecipe.filmID = "kodak_portra_400"
        let portra = try Formula(name: "Portra Everyday", parts: [.look], from: portraRecipe, luts: [])

        // applyFrame: true, applyDarkroom: false -> strips Darkroom edge/date, KEEPS centered 3:2 Frame crop & brightlines!
        let frameOnlyEZ = CameraEZSettings.ezRecipe(
            from: autoboy, applyFrame: true, applyDarkroom: false, rawTarget: false,
            imageSize: CGSize(width: 4032, height: 3024))
        precondition(
            frameOnlyEZ.flags["camera.auto_exposure"] == false,
            "EZ recipe must force As-Shot camera (auto_exposure = false)")
        precondition(
            frameOnlyEZ.dateBack == nil && frameOnlyEZ.filmEdgeLayout == nil,
            "applyDarkroom: false must strip Darkroom edge and date back")
        precondition(
            frameOnlyEZ.crop.aspect == .threeTwo
                && abs(frameOnlyEZ.crop.normalizedRect.midX - 0.5) < 1e-4
                && abs(frameOnlyEZ.crop.normalizedRect.midY - 0.5) < 1e-4
                && frameOnlyEZ.crop.normalizedRect.height < 0.99,
            "applyFrame: true must retain centered 3:2 crop even when applyDarkroom is false")
        precondition(
            abs((CameraEZSettings.brightlineAspect(for: autoboy, applyFrame: true, applyDarkroom: false) ?? 0) - 1.5) < 1e-5,
            "Expected 3:2 brightline when applyFrame is true and applyDarkroom is false")

        // applyFrame: false, applyDarkroom: false -> uncropped 4:3, no Darkroom, no brightlines.
        let lookOnlyEZ = CameraEZSettings.ezRecipe(
            from: autoboy, applyFrame: false, applyDarkroom: false,
            imageSize: CGSize(width: 4032, height: 3024))
        precondition(
            lookOnlyEZ.crop == CropSelection() && lookOnlyEZ.filmEdgeLayout == nil && lookOnlyEZ.dateBack == nil,
            "applyFrame: false + applyDarkroom: false must leave crop and darkroom untouched")
        precondition(
            CameraEZSettings.brightlineAspect(for: autoboy, applyFrame: false, applyDarkroom: false) == nil,
            "Brightline must be nil when both applyFrame and applyDarkroom are false")

        // Borderless XPan Frame formula works with applyDarkroom: false!
        let xpanEZ = CameraEZSettings.ezRecipe(
            from: xpanBorderless, applyFrame: true, applyDarkroom: false,
            imageSize: CGSize(width: 4032, height: 3024))
        precondition(
            xpanEZ.crop.aspect == .panorama135 && abs(xpanEZ.crop.normalizedRect.midY - 0.5) < 1e-4,
            "Borderless XPan formula did not apply centered 36:13 crop")
        precondition(
            abs((CameraEZSettings.brightlineAspect(for: xpanBorderless, applyFrame: true, applyDarkroom: false) ?? 0) - (36.0 / 13.0)) < 1e-5,
            "Borderless XPan formula did not produce 36:13 brightlines")
        precondition(
            CameraEZSettings.brightlineAspect(for: xpanBorderless, applyFrame: false, applyDarkroom: true) == nil,
            "Disabling applyFrame must hide borderless XPan brightlines")

        // applyFrame: true, applyDarkroom: true -> retains Darkroom gate & date back.
        let withDarkroom = CameraEZSettings.ezRecipe(
            from: autoboy, applyFrame: true, applyDarkroom: true,
            imageSize: CGSize(width: 4032, height: 3024))
        precondition(
            withDarkroom.flags["camera.auto_exposure"] == false
                && withDarkroom.dateBack?.enabled == true
                && withDarkroom.filmEdgeLayout != nil,
            "applyDarkroom: true must retain Darkroom gate and date back")
        precondition(
            abs((CameraEZSettings.brightlineAspect(for: autoboy, applyFrame: true, applyDarkroom: true) ?? 0) - 1.5) < 1e-5,
            "Expected 3:2 (1.5) brightline gate aspect for Autoboy")
        precondition(
            CameraEZSettings.brightlineAspect(for: portra, applyFrame: true, applyDarkroom: true) == nil,
            "Brightline gate aspect should be nil when formula has no frame or film gate")
        var panoEdge = FilmEdgeLayout.newDefault()
        panoEdge.setFrameChoice(.film35Panorama)
        var panoFormula = autoboy
        panoFormula.recipe.filmEdgeLayout = panoEdge
        precondition(
            abs((CameraEZSettings.brightlineAspect(for: panoFormula, applyFrame: true, applyDarkroom: true) ?? 0) - (36.0 / 13.0)) < 1e-5,
            "Expected 36:13 brightline gate aspect for 135 Panorama")

        // 10. Capture format & high-resolution persistence across fresh CameraModel instances and EZ toggle.
        let savedFormat = UserDefaults.standard.object(forKey: CameraModel.preferredFormatKey)
        let savedHighRes = UserDefaults.standard.object(forKey: CameraModel.preferredHighResolutionKey)
        let savedEZ = UserDefaults.standard.object(forKey: CameraEZSettings.enabledKey)
        defer {
            if let savedFormat { UserDefaults.standard.set(savedFormat, forKey: CameraModel.preferredFormatKey) }
            else { UserDefaults.standard.removeObject(forKey: CameraModel.preferredFormatKey) }
            if let savedHighRes { UserDefaults.standard.set(savedHighRes, forKey: CameraModel.preferredHighResolutionKey) }
            else { UserDefaults.standard.removeObject(forKey: CameraModel.preferredHighResolutionKey) }
            if let savedEZ { UserDefaults.standard.set(savedEZ, forKey: CameraEZSettings.enabledKey) }
            else { UserDefaults.standard.removeObject(forKey: CameraEZSettings.enabledKey) }
        }
        UserDefaults.standard.removeObject(forKey: CameraModel.preferredFormatKey)
        UserDefaults.standard.removeObject(forKey: CameraModel.preferredHighResolutionKey)
        UserDefaults.standard.set(false, forKey: CameraEZSettings.enabledKey)
        let persistModel = CameraModel(library: library)
        persistModel.format = .heic
        await persistModel.setHighResolution(true)
        precondition(UserDefaults.standard.string(forKey: CameraModel.preferredFormatKey) == CameraFormat.heic.rawValue)
        precondition(UserDefaults.standard.bool(forKey: CameraModel.preferredHighResolutionKey) == true)
        persistModel.ezEnabled = true
        // With the bundled Autoboy Caption built-in starter, EZ Mode activates immediately out of the box.
        precondition(
            persistModel.isEZActive
                && persistModel.ezFormula?.id == BuiltInFormulae.all.first?.id,
            "isEZActive must activate with bundled built-in Autoboy Caption")
        // Hiding all built-ins (with no user formulae) deactivates EZ Mode cleanly.
        for builtIn in BuiltInFormulae.all {
            try await library.formulae.setHiddenBuiltIn(builtIn.id, true)
        }
        precondition(!persistModel.isEZActive, "isEZActive must be false when no formulae are visible")
        try await library.formulae.restoreBuiltIns()
        precondition(persistModel.isEZActive, "Restoring built-ins must reactivate EZ Mode")
        // EZ Mode caps high-res temporarily without erasing the user's persisted preference.
        precondition(UserDefaults.standard.bool(forKey: CameraModel.preferredHighResolutionKey) == true)

        // Halation amount multiplier range must be 0x...20x (while preserving uncapped manual input).
        let halationDef = ParameterDefinition.byPath["film_render.halation.halation_amount"]
        precondition(
            halationDef?.sliderRange == 0.0...20.0 && halationDef?.minimum == 0.0 && halationDef?.maximum == nil,
            "Expected halation_amount sliderRange 0...20, got \(String(describing: halationDef?.sliderRange))")

        // CameraInbox.canonicalURL must collapse iOS /private/var/... and /var/... even for deleted files,
        // preventing EZ Mode and thumbnail coordinator URL key misses after removeCapture(url).
        let varURL = URL(fileURLWithPath: "/var/mobile/Containers/Data/Application/TEST/CameraInbox/IMG_0050.dng")
        let privateVarURL = URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application/TEST/CameraInbox/IMG_0050.dng")
        precondition(
            CameraInbox.canonicalURL(varURL) == CameraInbox.canonicalURL(privateVarURL)
                && CameraInbox.canonicalURL(privateVarURL).path == varURL.path,
            "canonicalURL failed to unify /private/var and /var paths")
        let tmpPath = temp.appendingPathComponent("deleted-canonical-check.dng").path
        let privateTmpURL = URL(fileURLWithPath: tmpPath.hasPrefix("/private") ? tmpPath : "/private" + tmpPath)
        let plainTmpURL = URL(fileURLWithPath: privateTmpURL.path.replacingOccurrences(of: "/private/tmp/", with: "/tmp/"))
        precondition(
            CameraInbox.canonicalURL(privateTmpURL) == CameraInbox.canonicalURL(plainTmpURL),
            "canonicalURL failed to unify /private/tmp and /tmp for nonexistent file")
        var crossPrefixCoord = CameraThumbnailCoordinator()
        let tPrefix = crossPrefixCoord.issueToken(
            format: .proRAW, highResolution: false, standardMegapixels: 12, flash: false)
        crossPrefixCoord.didStoreToInbox(
            result: .init(
                token: tPrefix,
                url: varURL,
                requestedDimensions: dims,
                resolvedDimensions: dims,
                deliveredWidth: 120,
                deliveredHeight: 90,
                thumbnail: still1,
                exposureMs: 1,
                serializationMs: 1,
                writeMs: 1))
        let committedPrefix = crossPrefixCoord.didRecoverImports([privateVarURL: futurePhoto])
        precondition(
            committedPrefix?.id == futurePhoto.id,
            "CameraThumbnailCoordinator missed commit across /var vs /private/var URLs")

        // CameraEZCoordinator must match shots across /var vs /private/var canonical URLs.
        CameraEZCoordinator.shared.resetForTesting()
        let ezSnap = CameraEZSnapshot(
            formula: BuiltInFormulae.all[0], applyFrame: true, applyDarkroom: true,
            storage: .both, sizeTier: .large)
        CameraEZCoordinator.shared.register(ezSnap, for: varURL)
        precondition(
            CameraEZCoordinator.shared.take(for: privateVarURL)?.formula.id == BuiltInFormulae.all[0].id
                && CameraEZCoordinator.shared.take(for: varURL) == nil,
            "CameraEZCoordinator failed canonical URL lookup or single-consume semantics")

        let savedSizeTier = UserDefaults.standard.object(forKey: CameraEZSettings.sizeTierKey)
        let savedApplyFrame = UserDefaults.standard.object(forKey: CameraEZSettings.applyFrameKey)
        let savedApplyDarkroom = UserDefaults.standard.object(forKey: CameraEZSettings.applyDarkroomKey)
        let savedStorage = UserDefaults.standard.object(forKey: CameraEZSettings.storageKey)
        defer {
            if let savedSizeTier { UserDefaults.standard.set(savedSizeTier, forKey: CameraEZSettings.sizeTierKey) }
            else { UserDefaults.standard.removeObject(forKey: CameraEZSettings.sizeTierKey) }
            if let savedApplyFrame { UserDefaults.standard.set(savedApplyFrame, forKey: CameraEZSettings.applyFrameKey) }
            else { UserDefaults.standard.removeObject(forKey: CameraEZSettings.applyFrameKey) }
            if let savedApplyDarkroom { UserDefaults.standard.set(savedApplyDarkroom, forKey: CameraEZSettings.applyDarkroomKey) }
            else { UserDefaults.standard.removeObject(forKey: CameraEZSettings.applyDarkroomKey) }
            if let savedStorage { UserDefaults.standard.set(savedStorage, forKey: CameraEZSettings.storageKey) }
            else { UserDefaults.standard.removeObject(forKey: CameraEZSettings.storageKey) }
        }
        UserDefaults.standard.removeObject(forKey: CameraEZSettings.sizeTierKey)
        UserDefaults.standard.removeObject(forKey: CameraEZSettings.applyFrameKey)
        UserDefaults.standard.removeObject(forKey: CameraEZSettings.applyDarkroomKey)
        UserDefaults.standard.removeObject(forKey: CameraEZSettings.storageKey)
        precondition(CameraEZSettings.defaultApplyFrame == true,
                     "EZ Apply Frame must default to true")
        precondition(CameraEZSettings.defaultApplyDarkroom == true,
                     "EZ Apply Darkroom must default to true")
        precondition(CameraEZSettings.Storage.allCases == [.photosOnly, .appOnly, .both]
                     && CameraEZSettings.Storage.allCases.map(\.rawValue) == ["photos_only", "app_only", "keep"],
                     "Unexpected EZ Storage order/cases: \(CameraEZSettings.Storage.allCases)")
        precondition(CameraEZSettings.defaultStorage == .both
                     && CameraEZSettings.Storage(storedValue: "both") == .both
                     && CameraEZSettings.Storage(storedValue: "keep") == .both,
                     "EZ Storage default or legacy mapping broken")
        precondition(CameraEZSettings.defaultSizeTier == .large,
                     "EZ Mode must default to L (3840px), got \(CameraEZSettings.defaultSizeTier)")
        precondition(CameraEZSettings.defaultSizeTier.exportSize == .longEdge(3840)
                     && CameraEZSettings.defaultSizeTier.ezJPEGQuality < 0.90)

        // EZ Mode .appOnly applies random-caption EZ recipe directly in PhotoLibrary without purging.
        var randomAutoboy = autoboy
        randomAutoboy.recipe.dateBack?.content = .autoboyCaption
        randomAutoboy.recipe.dateBack?.randomPhrase = true
        let phrases = Set((0..<24).compactMap { _ in
            CameraEZSettings.ezRecipe(
                from: randomAutoboy, applyFrame: true, applyDarkroom: true,
                imageSize: CGSize(width: 4032, height: 3024)
            ).dateBack?.autoboyPhrase
        })
        precondition(phrases.count >= 4, "EZ Mode with randomPhrase did not roll varied captions")

        let ezURL = temp.appendingPathComponent("ez-app-only.jpg")
        try makeJPEG(exifDate: "2026:12:03 12:00:00", r: 0.4, g: 0.5, b: 0.6).write(to: ezURL)
        let ezPhoto = try await library.importPhoto(ezURL)
        let processor = CameraEZProcessor()
        await withCheckedContinuation { continuation in
            Task {
                await processor.enqueue(
                    photo: ezPhoto,
                    formula: randomAutoboy,
                    applyFrame: true,
                    applyDarkroom: true,
                    storage: .appOnly,
                    sizeTier: .large,
                    library: library,
                    onComplete: { continuation.resume() })
            }
        }
        precondition(library.photo(ezPhoto.id) != nil, ".appOnly must keep photo in App Library")
        let ezApplied = try library.recipe(ezPhoto.id)
        precondition(ezApplied?.appliedFormulaLabel?.contains("Autoboy") == true
                     && ezApplied?.dateBack?.isActiveInFrame == true,
                     ".appOnly did not persist EZ recipe onto photo")

        // EZ Mode .both via CameraInbox -> recoverCaptureBatch -> CameraEZProcessor (skipSystemPhotos: true).
        let inbox = CameraInbox(root: library.files.root)
        let bothStored = try inbox.store(
            makeJPEG(exifDate: "2026:12:03 12:01:00", r: 0.7, g: 0.3, b: 0.2),
            fileExtension: "jpg")
        let bothReport = await library.recoverCaptureBatch(includeQuarantined: false)
        guard let bothPhoto = bothReport.importedByURL[CameraInbox.canonicalURL(bothStored)] else {
            preconditionFailure(".both CameraInbox canonical URL lookup missed in importedByURL")
        }
        await withCheckedContinuation { continuation in
            Task {
                await processor.enqueue(
                    photo: bothPhoto,
                    formula: BuiltInFormulae.all[0],
                    applyFrame: true,
                    applyDarkroom: true,
                    storage: .both,
                    sizeTier: .large,
                    library: library,
                    skipSystemPhotos: true,
                    onComplete: { continuation.resume() })
            }
        }
        precondition(
            library.photo(bothPhoto.id)?.hasEdits == true,
            ".both must keep edited photo in App Library")
        let bothApplied = try library.recipe(bothPhoto.id)
        precondition(
            bothApplied?.appliedFormulaLabel?.contains("rxnCaption") == true,
            ".both did not persist rxnCaption EZ recipe onto photo")
        precondition(
            BuiltInFormulae.all.count == 2 && BuiltInFormulae.all[1].name == "rxnBW",
            "Expected rxnBW as second built-in formula")
        let bwEZ = CameraEZSettings.ezRecipe(
            from: BuiltInFormulae.all[1], applyFrame: true, applyDarkroom: true,
            imageSize: CGSize(width: 4032, height: 3024))
        precondition(
            bwEZ.tone.monochrome && bwEZ.filmEdgeLayout != nil && bwEZ.appliedFormulaLabel == "rxnBW",
            "rxnBW EZ recipe missing monochrome or film edge")

        // EZ Mode .photosOnly via CameraInbox -> recoverCaptureBatch -> CameraEZProcessor (skipSystemPhotos: true).
        let photosOnlyStored = try inbox.store(
            makeJPEG(exifDate: "2026:12:03 12:02:00", r: 0.2, g: 0.6, b: 0.8),
            fileExtension: "jpg")
        let photosOnlyReport = await library.recoverCaptureBatch(includeQuarantined: false)
        guard let photosOnlyPhoto = photosOnlyReport.importedByURL[CameraInbox.canonicalURL(photosOnlyStored)] else {
            preconditionFailure(".photosOnly CameraInbox canonical URL lookup missed in importedByURL")
        }
        await withCheckedContinuation { continuation in
            Task {
                await processor.enqueue(
                    photo: photosOnlyPhoto,
                    formula: BuiltInFormulae.all[0],
                    applyFrame: true,
                    applyDarkroom: true,
                    storage: .photosOnly,
                    sizeTier: .large,
                    library: library,
                    skipSystemPhotos: true,
                    onComplete: { continuation.resume() })
            }
        }
        precondition(
            library.photo(photosOnlyPhoto.id) == nil,
            ".photosOnly must purge photo from App Library after successful export")

        print("PASS: camera thumbnail token handoff, out-of-order burst immunity, future-date latestAddedPhoto immunity, write-failure revert, pause-bypassing cameraThumbnail, exposure bias clamping, format/resolution persistence, Camera EZ Mode, and CameraModel lifecycle reconciliation")
    }
}

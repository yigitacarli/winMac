import XCTest
@testable import WinMac

final class AutoQuitProtectionPolicyTests: XCTestCase {
    @MainActor func testFreshNeutralDefaultsPersistWithoutPersonalizedLegacyHardlocks() throws {
        let name="WinMac.O1.Public.\(UUID())"
        let defaults=try XCTUnwrap(UserDefaults(suiteName:name))
        defer{defaults.removePersistentDomain(forName:name)}
        let first=AppSettings(defaults:defaults)
        XCTAssertEqual(first.swiftQuitExcludedApps,AutoQuitProtectionPolicy.freshExclusions)
        XCTAssertFalse(first.swiftQuitProtection.legacyCompatibility)
        XCTAssertFalse(first.swiftQuitEnabled)
        first.swiftQuitEnabled=true
        let restarted=AppSettings(defaults:defaults)
        XCTAssertFalse(restarted.swiftQuitProtection.legacyCompatibility)
        XCTAssertEqual(restarted.swiftQuitExcludedApps,AutoQuitProtectionPolicy.freshExclusions)
        XCTAssertFalse(AutoQuitSafety.isExcluded(bundleID:"com.google.antigravity",name:"Antigravity",
            exclusions:Set(restarted.swiftQuitExcludedApps),protection:restarted.swiftQuitProtection))
        XCTAssertTrue(AutoQuitSafety.isExcluded(bundleID:"com.apple.finder",name:"Finder",
            exclusions:[],protection:restarted.swiftQuitProtection))
    }

    @MainActor func testLegacySavedPreferencesByteSemanticsAndExactOverrideAfterRelaunch() throws {
        let name="WinMac.O1.Legacy.\(UUID())"
        let defaults=try XCTUnwrap(UserDefaults(suiteName:name))
        defer{defaults.removePersistentDomain(forName:name)}
        let original:[String:Any]=["swiftQuitEnabled":true,"swiftQuitExcludedApps":["COM.Apple.Music","example.custom"],"mousePointerEnabled":true]
        defaults.setPersistentDomain(original,forName:name)
        let settings=AppSettings(defaults:defaults)
        XCTAssertEqual(defaults.persistentDomain(forName:name)! as NSDictionary,original as NSDictionary)
        XCTAssertTrue(settings.swiftQuitProtection.legacyCompatibility)
        for id in AutoQuitSafety.legacyProtectedBundleIDs {
            XCTAssertTrue(AutoQuitSafety.isExcluded(bundleID:id,name:"",exclusions:Set(settings.swiftQuitExcludedApps),
                protection:settings.swiftQuitProtection),id)
        }
        XCTAssertTrue(AutoQuitSafety.isExcluded(bundleID:"example.virtual",name:"Parallels",exclusions:[],protection:settings.swiftQuitProtection))
        let consent=Date(timeIntervalSince1970:100)
        XCTAssertTrue(settings.removeQuitProtection(bundleID:"com.apple.music",name:"Music",now:consent))
        XCTAssertEqual(settings.swiftQuitExcludedApps,["example.custom"])
        XCTAssertEqual(defaults.stringArray(forKey:"swiftQuitExcludedApps"),["COM.Apple.Music","example.custom"],"Retain exact safe legacy fallback")
        let restarted=AppSettings(defaults:defaults)
        XCTAssertEqual(restarted.swiftQuitProtection,settings.swiftQuitProtection)
        XCTAssertEqual(restarted.swiftQuitExcludedApps,["example.custom"])
        var app=AutoQuitApplication(identity:.init(pid:7,launchDate:Date(timeIntervalSince1970:99)),bundleID:"COM.Apple.Music",name:"Music",bundlePath:"/Applications/Music.app")
        let config=AutoQuitConfiguration(enabled:true,trusted:true,exclusions:Set(restarted.swiftQuitExcludedApps),delay:2,protection:restarted.swiftQuitProtection)
        XCTAssertFalse(AutoQuitSafety.isEnrollmentCandidate(app,ownPID:1,config:config))
        XCTAssertFalse(AutoQuitSafety.isEligible(app,ownPID:1,config:config,now:Date(timeIntervalSince1970:200)))
        app = .init(identity:.init(pid:7,launchDate:Date(timeIntervalSince1970:101)),bundleID:"com.apple.Music",name:"Music",bundlePath:"/Applications/Music.app")
        XCTAssertTrue(AutoQuitSafety.isEligible(app,ownPID:1,config:config,now:Date(timeIntervalSince1970:200)))
        XCTAssertTrue(restarted.swiftQuitProtection.isDeferred(bundleID:"com.apple.music",launchDate:nil))
        XCTAssertFalse(settings.removeQuitProtection(bundleID:"com.apple.finder",name:"Finder",now:consent))
        XCTAssertTrue(restarted.addQuitProtection(bundleID:"com.apple.Music"))
        XCTAssertFalse(restarted.swiftQuitProtection.isDeferred(bundleID:"com.apple.music",launchDate:consent))
        XCTAssertTrue(AutoQuitSafety.isExcluded(bundleID:"com.apple.music",name:"Music",exclusions:Set(restarted.swiftQuitExcludedApps),protection:restarted.swiftQuitProtection))
    }

    @MainActor func testLegacyDynamicProtectedRowsAndExactRemovalDoNotAffectOtherApps() throws {
        let name="WinMac.O1.Dynamic.\(UUID())"
        let defaults=try XCTUnwrap(UserDefaults(suiteName:name))
        defer{defaults.removePersistentDomain(forName:name)}
        defaults.set(true,forKey:"didMigrateToMenuBarOnly_v18")
        let settings=AppSettings(defaults:defaults)
        XCTAssertEqual(settings.swiftQuitExcludedApps, AutoQuitProtectionPolicy.legacyFallbackExclusions)
        let apps=[PanelAppInfo(id:"example.virtual",name:"Parallels",runtimeName:"Parallels"),PanelAppInfo(id:"example.other",name:"Parallels",runtimeName:"Parallels")]
        let before=PanelExclusionPolicy.effectiveIDs(saved:settings.swiftQuitExcludedApps,protection:settings.swiftQuitProtection,running:apps)
        XCTAssertTrue(before.contains("example.virtual")); XCTAssertTrue(before.contains("example.other"))
        XCTAssertTrue(settings.removeQuitProtection(bundleID:"example.virtual",name:"Parallels",now:Date(timeIntervalSince1970:100)))
        let after=PanelExclusionPolicy.effectiveIDs(saved:settings.swiftQuitExcludedApps,protection:settings.swiftQuitProtection,running:apps)
        XCTAssertFalse(after.contains("example.virtual"));XCTAssertTrue(after.contains("example.other"))
        XCTAssertFalse(AutoQuitSafety.isExcluded(bundleID:"EXAMPLE.VIRTUAL",name:"Parallels",exclusions:[],protection:settings.swiftQuitProtection))
        XCTAssertTrue(AutoQuitSafety.isExcluded(bundleID:"example.other",name:"Parallels",exclusions:[],protection:settings.swiftQuitProtection))
        XCTAssertTrue(settings.addQuitProtection(bundleID:"example.virtual"))
        XCTAssertTrue(settings.swiftQuitExcludedApps.contains("example.virtual"))
    }
    @MainActor func testConsentSnapshotsSurviveClockRollbackAndCorruptAuthorityFailsClosed() throws {
        let name="WinMac.O1.Clock.\(UUID())"
        let defaults=try XCTUnwrap(UserDefaults(suiteName:name))
        defer{defaults.removePersistentDomain(forName:name)}
        defaults.set(["example.custom"],forKey:"swiftQuitExcludedApps")
        let settings=AppSettings(defaults:defaults)
        let running=AutoQuitProcessIdentity(pid:91,launchDate:Date(timeIntervalSince1970:200))
        // Wall clock moved backwards, but already-running identity stays protected.
        XCTAssertTrue(settings.removeQuitProtection(bundleID:"example.custom",name:"Custom",
            now:Date(timeIntervalSince1970:100),observedRunning:[running]))
        let restarted=AppSettings(defaults:defaults)
        var config=AutoQuitConfiguration(enabled:true,trusted:true,exclusions:Set(restarted.swiftQuitExcludedApps),delay:2,protection:restarted.swiftQuitProtection)
        let old=AutoQuitApplication(identity:running,bundleID:"example.custom",name:"Custom",bundlePath:"/Applications/Custom.app")
        XCTAssertFalse(AutoQuitSafety.isEligible(old,ownPID:1,config:config,now:Date(timeIntervalSince1970:500)))
        let fresh=AutoQuitApplication(identity:.init(pid:91,launchDate:Date(timeIntervalSince1970:201)),bundleID:"example.custom",name:"Custom",bundlePath:"/Applications/Custom.app")
        XCTAssertTrue(AutoQuitSafety.isEligible(fresh,ownPID:1,config:config,now:Date(timeIntervalSince1970:500)))
        XCTAssertTrue(restarted.swiftQuitProtection.isDeferred(bundleID:"example.custom",launchDate:nil,pid:91))
        XCTAssertTrue(restarted.addQuitProtection(bundleID:"example.new"))
        let oldFallback=try XCTUnwrap(defaults.stringArray(forKey:"swiftQuitExcludedApps"))
        XCTAssertTrue(oldFallback.contains("example.custom")); XCTAssertTrue(oldFallback.contains("example.new"))
        defaults.set(Data("corrupt".utf8),forKey:AutoQuitProtectionPolicy.key)
        let invalid=AppSettings(defaults:defaults)
        XCTAssertTrue(invalid.swiftQuitProtection.malformed)
        config.protection=invalid.swiftQuitProtection
        XCTAssertFalse(config.permitsMonitoring)
        XCTAssertFalse(AutoQuitSafety.isEligible(fresh,ownPID:1,config:config,now:Date(timeIntervalSince1970:500)))
        XCTAssertFalse(invalid.removeQuitProtection(bundleID:"example.new",name:"New"))
    }

    @MainActor func testIncompleteAuthoritativeConsentRecordNeverEnablesMonitoring() throws {
        let name="WinMac.O1.Incomplete.\(UUID())"
        let defaults=try XCTUnwrap(UserDefaults(suiteName:name))
        defer { defaults.removePersistentDomain(forName:name) }
        var incomplete=AutoQuitProtectionPolicy.legacy
        XCTAssertTrue(incomplete.removeProtection(bundleID:"example.custom",at:Date(timeIntervalSince1970:100)))
        // Bypass normal production atomic apply solely to model incomplete
        // stored authority from a previous failure or manual corruption.
        defaults.set(try JSONEncoder().encode(incomplete),forKey:AutoQuitProtectionPolicy.key)
        XCTAssertTrue(AutoQuitProtectionPolicy.load(defaults).malformed)
    }

}

import Foundation

/// Models a single WebKit Content Blocker rule conforming to Apple's JSON schema.
struct ContentBlockerRule: Codable, Equatable {
    struct Trigger: Codable, Equatable {
        let urlFilter: String
        var loadType: [String]?
        var resourceType: [String]?
        var ifDomain: [String]?
        var unlessDomain: [String]?

        enum CodingKeys: String, CodingKey {
            case urlFilter = "url-filter"
            case loadType = "load-type"
            case resourceType = "resource-type"
            case ifDomain = "if-domain"
            case unlessDomain = "unless-domain"
        }
    }

    struct Action: Codable, Equatable {
        let type: String
        var selector: String?
    }

    let trigger: Trigger
    let action: Action
}

enum RuleCategory: String, CaseIterable {
    case ads
    case popups
    case trackers
    case cosmetic
    case annoyances
}

/// Compiles user settings, built-in domain/cosmetic lists, custom blocklists,
/// and allowlists into a WebKit-valid Safari Content Blocker JSON payload.
enum RuleEngine {
    // Major display, native, and programmatic ad networks (blocked everywhere).
    static let adNetworkDomains: [String] = [
        "doubleclick.net",
        "googlesyndication.com",
        "googleadservices.com",
        "googletagservices.com",
        "adservice.google.com",
        "pagead2.googlesyndication.com",
        "tpc.googlesyndication.com",
        "amazon-adsystem.com",
        "aax.amazon-adsystem.com",
        "taboola.com",
        "outbrain.com",
        "criteo.com",
        "criteo.net",
        "adnxs.com",
        "rubiconproject.com",
        "pubmatic.com",
        "openx.net",
        "casalemedia.com",
        "indexww.com",
        "smartadserver.com",
        "media.net",
        "adroll.com",
        "revcontent.com",
        "mgid.com",
        "sharethrough.com",
        "teads.tv",
        "yieldmo.com",
        "gumgum.com",
        "3lift.com",
        "lijit.com",
        "bidswitch.net",
        "adform.net",
        "advertising.com",
        "moatads.com",
        "serving-sys.com",
        "flashtalking.com",
        "adsrvr.org",
        "turn.com",
        "rlcdn.com",
        "tapad.com",
        "mathtag.com",
        "everesttech.net",
        "adtechus.com",
        "undertone.com",
        "sonobi.com",
        "kargo.com",
        "zemanta.com",
        "spotxchange.com",
        "springserve.com",
        "aniview.com",
        "connatix.com",
        "primis.tech",
        "vidoomy.com",
        "ezoic.net",
        "mediavine.com",
        "adthrive.com",
        "raptive.com",
        "buysellads.com",
        "carbonads.com",
        "carbonads.net",
        "infolinks.com",
        "skimresources.com",
        "viglink.com",
        "btloader.com",
        "adlightning.com",
        "prebid.org",
        "33across.com",
        "triplelift.com",
        "unrulymedia.com",
        "yieldlove.com",
        "seedtag.com",
        "imasdk.googleapis.com",
        "s0.2mdn.net",
        "pubads.g.doubleclick.net",
        "securepubads.g.doubleclick.net",
        "ads.stickyadstv.com",
        "vdo.ai",
        "playwire.com",
        "anyclip.com",
        "brid.tv",
        "ex.co",
        "adskeeper.com",
        "adskeeper.co.uk",
        "bidgear.com",
        "magsrv.com",
        "pemsrv.com",
        "adtng.com",
        "adsco.re"
    ]

    // Aggressive popup, popunder, redirect, and malvertising networks (blocked on 1st and 3rd party).
    static let popupAndMalvertisingDomains: [String] = [
        "popads.net",
        "popcash.net",
        "propellerads.com",
        "propellerclick.com",
        "propellerpops.com",
        "adsterra.com",
        "adsterratools.com",
        "highperformanceformat.com",
        "topcreativeformat.com",
        "profitabledisplaynetwork.com",
        "profitablegatecpm.com",
        "effectivegatecpm.com",
        "exoclick.com",
        "exosrv.com",
        "realsrv.com",
        "juicyads.com",
        "trafficjunky.net",
        "trafficstars.com",
        "hilltopads.net",
        "hilltopads.com",
        "clickadu.com",
        "admaven.com",
        "ad-maven.com",
        "monetag.com",
        "onclicka.com",
        "onclickperformance.com",
        "onclickmax.com",
        "galaksion.com",
        "zeropark.com",
        "pushground.com",
        "evadav.com",
        "richpush.co",
        "bidvertiser.com",
        "adcash.com",
        "acscdn.com",
        "popmyads.com",
        "popunder.net",
        "popundertotal.com",
        "poperblocker.com",
        "plugrush.com",
        "ero-advertising.com",
        "clickadilla.com",
        "twinred.com",
        "tsyndicate.com",
        "traffichunt.com",
        "trafficfactory.biz",
        "directrev.com",
        "yllix.com",
        "a-ads.com",
        "coinzilla.com",
        "bitmedia.io",
        "cointraffic.io",
        "mellowads.com",
        "revenuehits.com",
        "adblade.com",
        "chitika.net",
        "shorte.st",
        "adf.ly",
        "ouo.io",
        "linkvertise.com",
        "notix.io",
        "inpagepush.com",
        "pushame.com",
        "notifpush.com",
        "propu.sh",
        "onesignal.com",
        "izooto.com",
        "pushcrew.com",
        "subscribers.com",
        "gravitec.net",
        "pushnami.com",
        "pushwoosh.com",
        "webpushs.com",
        "alwingulla.com",
        "thubanoa.com",
        "clksite.com",
        "onclkds.com",
        "deloplen.com",
        "dolohen.com"
    ]

    // Analytics, behavioral trackers, and social tracking beacons (blocked third-party).
    static let trackerDomains: [String] = [
        "google-analytics.com",
        "googletagmanager.com",
        "hotjar.com",
        "hotjar.io",
        "mixpanel.com",
        "segment.io",
        "segment.com",
        "fullstory.com",
        "mouseflow.com",
        "crazyegg.com",
        "clarity.ms",
        "chartbeat.com",
        "chartbeat.net",
        "scorecardresearch.com",
        "quantserve.com",
        "quantcount.com",
        "connect.facebook.net",
        "pixel.facebook.com",
        "analytics.tiktok.com",
        "snap.licdn.com",
        "px.ads.linkedin.com",
        "ads-twitter.com",
        "static.ads-twitter.com",
        "analytics.twitter.com",
        "sc-static.net",
        "tr.snapchat.com",
        "ct.pinterest.com",
        "s.pinimg.com",
        "bat.bing.com",
        "mc.yandex.ru",
        "bam.nr-data.net",
        "omtrdc.net",
        "demdex.net",
        "krxd.net",
        "bluekai.com",
        "exelator.com",
        "eyeota.net",
        "agkn.com",
        "liveramp.com",
        "pippio.com",
        "crwdcntrl.net",
        "branch.io",
        "app.link",
        "amplitude.com",
        "heapanalytics.com",
        "kissmetrics.com",
        "optimizely.com",
        "vwo.com",
        "pardot.com",
        "marketo.net",
        "hs-analytics.net",
        "hs-scripts.com",
        "hubspot.com",
        "doubleverify.com",
        "iasds01.com",
        "adsafeprotected.com"
    ]

    // Generic third-party ad URL patterns (strict WebKit URLFilterParser subset: NO | alternation).
    static let genericAdURLPatterns: [String] = [
        "^https?://[^/]+/ads/[a-z0-9._-]+\\.js",
        "^https?://[^/]+/ads/[a-z0-9._-]+\\.html",
        "^https?://[^/]+/ads/[a-z0-9._-]+\\.php",
        "^https?://[^/]+/adserver/",
        "^https?://[^/]+/adsystem/",
        "^https?://[^/]+/popunder",
        "^https?://[^/]+/popup[_-]?ad",
        "^https?://[^/]+/banner[_-]?ads?/",
        "^https?://[^/]+/pagead/",
        "^https?://[^/]+/prebid\\.js",
        "^https?://[^/]+/gpt/pubads_impl",
        "^https?://[^/]+/ads\\.js",
        "^https?://[^/]+/adframe\\.js",
        "^https?://[^/]+/popunder\\.js",
        "^https?://[^/]+/inpage[_-]?push",
        "^https?://[^/]+/interstitial[_-]?ad",
        "^https?://[^/]+/preroll[_-]?ad",
        "^https?://[^/]+/vast\\.xml",
        "^https?://[^/]+/vpaid",
        "^https?://ads\\.[a-z0-9-]+\\.[a-z]+/",
        "^https?://adservice\\.[a-z0-9-]+\\.[a-z]+/",
        "^https?://adserver\\.[a-z0-9-]+\\.[a-z]+/",
        "^https?://pop\\.[a-z0-9-]+\\.[a-z]+/",
        "^https?://track\\.[a-z0-9-]+\\.[a-z]+/",
        "^https?://pixel\\.[a-z0-9-]+\\.[a-z]+/"
    ]

    // Cosmetic selectors hidden natively by WebKit before layout/paint.
    static let cosmeticAdSelectors: [String] = [
        "ins.adsbygoogle",
        ".adsbygoogle",
        "[id^=\"google_ads_iframe\"]",
        "[id^=\"div-gpt-ad\"]",
        "[data-ad-slot]",
        "[data-ad-client]",
        "[data-google-query-id]",
        ".taboola-widget",
        "#taboola-below-article-thumbnails",
        "[id^=\"taboola-\"]",
        ".OUTBRAIN",
        "[data-widget-id^=\"OUTBRAIN\"]",
        ".mgbox",
        "[id^=\"M\"][id*=\"ScriptRoot\"]",
        ".revcontent",
        ".ad-banner",
        ".ad-container",
        ".ad-wrapper",
        ".ad-slot",
        ".ad-unit",
        ".ad-leaderboard",
        ".ad-sidebar",
        ".ad-sticky",
        ".sticky-ad",
        ".floating-ad",
        ".sponsored-ad",
        ".advertisement",
        ".advert-container",
        ".popup-ad",
        ".interstitial-ad",
        ".interstitial-overlay",
        ".interstitial-wrapper",
        "#interstitial",
        ".inpage-push",
        "[class*=\"inpage-push\"]",
        "[id*=\"inpage-push\"]",
        ".native-ad",
        ".native-banner",
        "[class*=\"native-ad\"]",
        ".banner-ad",
        ".web-banner",
        ".ad-box",
        ".ad-widget",
        ".ad-zone",
        ".ad-frame",
        ".ad-block",
        ".adsbox",
        ".ad_banner",
        ".ad_container",
        ".ad_wrapper",
        "#ad-banner",
        "#ad_banner",
        "[data-ad]",
        "[data-ads]",
        "[data-ad-unit]",
        ".ima-ad-container",
        ".video-ad",
        ".video-ads",
        ".jw-ad",
        ".vjs-ad-playing",
        "[class*=\"preroll\"]",
        "iframe[src*=\"doubleclick.net\"]",
        "iframe[src*=\"googlesyndication.com\"]",
        "iframe[src*=\"adnxs.com\"]",
        "iframe[src*=\"amazon-adsystem.com\"]",
        "iframe[src*=\"taboola.com\"]",
        "iframe[src*=\"outbrain.com\"]",
        "iframe[src*=\"criteo.\"]",
        "iframe[src*=\"popads.net\"]",
        "iframe[src*=\"exoclick.com\"]",
        "iframe[src*=\"adsterra.com\"]",
        "iframe[src*=\"propeller\"]",
        "iframe[src*=\"bidgear.com\"]",
        "iframe[src*=\"magsrv.com\"]",
        "iframe[src*=\"pemsrv.com\"]"
    ]

    // Annoyance & cookie/newsletter overlay selectors.
    static let annoyanceSelectors: [String] = [
        "#onetrust-banner-sdk",
        "#onetrust-consent-sdk",
        ".onetrust-pc-dark-filter",
        "#CybotCookiebotDialog",
        "#CybotCookiebotDialogBodyUnderlay",
        ".fc-consent-root",
        ".qc-cmp2-container",
        "#didomi-host",
        ".truste_overlay",
        ".truste_box_overlay",
        "#sp_message_container",
        "[id^=\"sp_message_container_\"]",
        ".evidon-barrier-wrapper",
        ".cc-window.cc-banner",
        ".cookie-banner",
        ".cookie-consent-banner",
        "#cookie-law-info-bar",
        ".newsletter-popup",
        ".newsletter-modal",
        ".exit-intent-popup",
        ".subscribe-overlay",
        ".fc-ab-root",
        ".adblock-warning",
        ".adblock-notice",
        ".adblock-detected",
        ".adblock-modal",
        ".anti-adblock",
        "#adblock-warning",
        "#adblock-notice",
        "#detect-adblock",
        "[class*=\"adblock-detect\"]",
        "[id*=\"adblock-detect\"]",
        ".push-notification-prompt",
        ".onesignal-slidedown-container",
        "#onesignal-slidedown-container",
        ".izooto-optin"
    ]

    static func domainRegex(_ domain: String) -> String {
        let escaped = domain.replacingOccurrences(of: ".", with: "\\.")
        return "^https?://([^/]+\\.)?\(escaped)[:/]"
    }

    /// Loads the pre-compiled AdGuard + EasyList + ShieldPad ruleset bundled into the app.
    static func loadBundledRules() -> [ContentBlockerRule] {
        guard let url = Bundle.main.url(forResource: "blockerList", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([ContentBlockerRule].self, from: data),
              !decoded.isEmpty else {
            return []
        }
        return decoded
    }

    static func compileRules(for settings: ProtectionSettings) -> [ContentBlockerRule] {
        var rules: [ContentBlockerRule] = []

        // Prefer the rich bundled AdGuard/EasyList ruleset whenever core ad or popup blocking is enabled.
        let bundled = loadBundledRules()
        if !bundled.isEmpty && (settings.blockAds || settings.blockPopupsAndRedirects) {
            rules = bundled.filter { rule in
                if rule.action.type == "css-display-none" {
                    return settings.blockCosmeticOverlays || settings.blockAnnoyancesAndCookieNags
                }
                if !settings.blockTrackers && rule.trigger.loadType == ["third-party"] {
                    return false
                }
                return true
            }
        } else {
            if settings.blockAds {
                for domain in adNetworkDomains {
                    rules.append(
                        ContentBlockerRule(
                            trigger: .init(urlFilter: domainRegex(domain)),
                            action: .init(type: "block")
                        )
                    )
                }
                for pattern in genericAdURLPatterns {
                    rules.append(
                        ContentBlockerRule(
                            trigger: .init(urlFilter: pattern, loadType: ["third-party"]),
                            action: .init(type: "block")
                        )
                    )
                }
            }

            if settings.blockPopupsAndRedirects {
                for domain in popupAndMalvertisingDomains {
                    rules.append(
                        ContentBlockerRule(
                            trigger: .init(urlFilter: domainRegex(domain)),
                            action: .init(type: "block")
                        )
                    )
                }
            }

            if settings.blockTrackers {
                for domain in trackerDomains {
                    rules.append(
                        ContentBlockerRule(
                            trigger: .init(urlFilter: domainRegex(domain), loadType: ["third-party"]),
                            action: .init(type: "block")
                        )
                    )
                }
            }

            if settings.blockCosmeticOverlays {
                rules.append(
                    ContentBlockerRule(
                        trigger: .init(urlFilter: ".*"),
                        action: .init(
                            type: "css-display-none",
                            selector: cosmeticAdSelectors.joined(separator: ", ")
                        )
                    )
                )
            }

            if settings.blockAnnoyancesAndCookieNags {
                rules.append(
                    ContentBlockerRule(
                        trigger: .init(urlFilter: ".*"),
                        action: .init(
                            type: "css-display-none",
                            selector: annoyanceSelectors.joined(separator: ", ")
                        )
                    )
                )
            }
        }

        // User-added custom blocked domains
        for rawDomain in settings.customBlockedDomains {
            if let domain = ProtectionSettings.normalizeDomain(rawDomain) {
                rules.append(
                    ContentBlockerRule(
                        trigger: .init(urlFilter: domainRegex(domain)),
                        action: .init(type: "block")
                    )
                )
            }
        }

        // Safari Content Blocker requires at least one valid rule in the JSON array.
        if rules.isEmpty {
            rules.append(
                ContentBlockerRule(
                    trigger: .init(urlFilter: "^https?://shieldpad-placeholder\\.invalid/"),
                    action: .init(type: "block")
                )
            )
        }

        // User-added allowlisted sites bypass all previous rules cleanly.
        let validAllowlist = settings.allowlistedDomains
            .compactMap { ProtectionSettings.normalizeDomain($0) }
            .map { "*\($0)" }

        if !validAllowlist.isEmpty {
            rules.append(
                ContentBlockerRule(
                    trigger: .init(urlFilter: ".*", ifDomain: validAllowlist),
                    action: .init(type: "ignore-previous-rules")
                )
            )
        }

        return rules
    }

    static func compileCoreFallbackRules(for settings: ProtectionSettings) -> [ContentBlockerRule] {
        var rules: [ContentBlockerRule] = []
        if settings.blockAds {
            for domain in adNetworkDomains {
                rules.append(.init(trigger: .init(urlFilter: domainRegex(domain)), action: .init(type: "block")))
            }
            for pattern in genericAdURLPatterns {
                rules.append(.init(trigger: .init(urlFilter: pattern, loadType: ["third-party"]), action: .init(type: "block")))
            }
        }
        if settings.blockPopupsAndRedirects {
            for domain in popupAndMalvertisingDomains {
                rules.append(.init(trigger: .init(urlFilter: domainRegex(domain)), action: .init(type: "block")))
            }
        }
        if settings.blockTrackers {
            for domain in trackerDomains {
                rules.append(.init(trigger: .init(urlFilter: domainRegex(domain), loadType: ["third-party"]), action: .init(type: "block")))
            }
        }
        if settings.blockCosmeticOverlays {
            rules.append(.init(trigger: .init(urlFilter: ".*"), action: .init(type: "css-display-none", selector: cosmeticAdSelectors.joined(separator: ", "))))
        }
        if settings.blockAnnoyancesAndCookieNags {
            rules.append(.init(trigger: .init(urlFilter: ".*"), action: .init(type: "css-display-none", selector: annoyanceSelectors.joined(separator: ", "))))
        }
        if rules.isEmpty {
            rules.append(.init(trigger: .init(urlFilter: "^https?://shieldpad-placeholder\\.invalid/"), action: .init(type: "block")))
        }
        return rules
    }

    static func compileJSONData(for settings: ProtectionSettings) throws -> Data {
        let rules = compileRules(for: settings)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        return try encoder.encode(rules)
    }

    @discardableResult
    static func writeCompiledRules(for settings: ProtectionSettings) throws -> Int {
        let rules = compileRules(for: settings)
        let encoder = JSONEncoder()
        let data = try encoder.encode(rules)
        if let destinationURL = SharedConstants.compiledRulesURL {
            try data.write(to: destinationURL, options: .atomic)
        }
        return rules.count
    }
}

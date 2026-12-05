import Foundation

/// One home for "who sent this?": robots, role addresses, services and lead forms. Email sorting and
/// People both ask here, so the two never disagree.
enum Senders {
    /// Website builders and directories whose lead emails count as inquiries, even from a no-reply address.
    static let leadSenders: [(domain: String, source: String)] = [
        ("theknot.com", "The Knot"), ("weddingwire.com", "WeddingWire"), ("thumbtack.com", "Thumbtack"),
        ("zola.com", "Zola"), ("yelp.com", "Yelp"), ("business.google.com", "Google"),
        ("squarespace.com", "Website form"), ("squarespace-mail.com", "Website form"), ("wix.com", "Website form"),
        ("wixforms.com", "Website form"), ("showit.co", "Website form"), ("honeybook.com", "Website form"),
        ("jotform.com", "Website form"), ("typeform.com", "Website form"), ("formspree.io", "Website form"),
        ("acuityscheduling.com", "Website form"),
    ]

    static func domain(of email: String) -> String? {
        guard let at = email.lastIndex(of: "@") else { return nil }
        let d = String(email[email.index(after: at)...]).lowercased()
        return d.isEmpty ? nil : d
    }

    /// Personal mail providers: a rule for "everyone at" one of these would catch strangers, so it's never offered.
    static let personalProviders: Set<String> = ["gmail.com", "googlemail.com", "icloud.com", "me.com", "mac.com", "yahoo.com",
                                                 "outlook.com", "hotmail.com", "live.com", "msn.com", "aol.com", "proton.me", "protonmail.com"]

    /// An organisation's own domain ("bloomco.example"), or nil for personal providers, lead forms, robots
    /// and sending services, where "everyone at" would mean strangers.
    static func orgDomain(of email: String) -> String? {
        guard let d = domain(of: email), !personalProviders.contains(d), !isLeadSender(email), !isRobot(email) else { return nil }
        if sendingServices.contains(where: { d == $0 || d.hasSuffix("." + $0) }) { return nil }
        return d
    }

    static func isLeadSender(_ email: String) -> Bool {
        guard let d = domain(of: email) else { return false }
        return leadSenders.contains { d == $0.domain || d.hasSuffix("." + $0.domain) }
    }

    private static let robotWords = ["noreply", "no-reply", "no_reply", "donotreply", "do-not-reply", "do_not_reply",
                                     "notification", "mailer-daemon", "postmaster", "bounce", "newsletter", "digest"]
    private static let sendingServices = ["github.com", "mcsv.net", "sendgrid.net", "mailgun.org", "amazonses.com",
                                          "hubspotemail.net", "klaviyomail.com", "calendar.google.com", "substack.com",
                                          "accounts.google.com"]

    /// A robot that never writes anything a person needs to answer: no-reply addresses, bounces, newsletters
    /// and bulk-sending services. Strict on purpose: role addresses (support@, billing@, orders@) are not
    /// robots, because a vendor or client can write from them, so the work check reads those.
    /// Lead forms and directories are never robots.
    static func isRobot(_ email: String) -> Bool {
        let e = email.lowercased()
        guard !isLeadSender(e), let at = e.lastIndex(of: "@") else { return false }
        let local = String(e[..<at]), domain = String(e[e.index(after: at)...])
        if robotWords.contains(where: local.contains) { return true }
        return sendingServices.contains { domain == $0 || domain.hasSuffix("." + $0) }
    }

    /// Not a person to list in People or on a project: robots, role addresses, shops and big services.
    static func isAutomated(_ email: String) -> Bool {
        let e = email.lowercased()
        let parts = e.split(separator: "@")
        guard parts.count == 2 else { return true }
        let local = String(parts[0]), domain = String(parts[1])
        let words = robotWords + ["unsubscribe", "automated", "alerts", "updates", "marketing", "receipts", "billing",
                                  "invoice", "calendar-server", "reply", "orders", "order-", "shop", "store", "promo",
                                  "deals", "offers", "rewards", "account", "security", "verify", "confirm", "feedback",
                                  "survey", "community", "events@", "press@"]
        if words.contains(where: local.contains) { return true }
        if ["news", "info-news", "notify", "support", "help", "team", "hello-news", "service", "customerservice",
            "care", "sales", "admin", "accounts", "membership", "members", "jobs", "careers"].contains(local) { return true }
        let services = sendingServices + [
            "zoom.us", "mailchimp.com", "facebookmail.com", "constantcontact.com", "intuit.com", "paypal.com",
            "venmo.com", "stripe.com", "google.com", "apple.com", "amazon.com", "linkedin.com", "instagram.com",
            "facebook.com", "x.com", "twitter.com", "uber.com", "lyft.com", "airbnb.com", "etsy.com", "shopify.com",
            "adobe.com", "dropbox.com", "notion.so", "slack.com", "canva.com", "microsoft.com", "youtube.com",
            "spotify.com", "netflix.com", "freshbooks.com", "calendly.com", "docusign.net", "eventbrite.com",
            "vimeo.com", "frame.io", "bhphotovideo.com", "adorama.com", "usps.com", "ups.com", "fedex.com",
        ] + leadSenders.map(\.domain)
        return services.contains { domain == $0 || domain.hasSuffix("." + $0) }
    }
}

// Lists shared with the Windows app.
enum Lists {
    static let basicAds: [String] = """
        doubleclick.net ad.doubleclick.net static.doubleclick.net stats.g.doubleclick.net cm.g.doubleclick.net
        googleads.g.doubleclick.net pubads.g.doubleclick.net securepubads.g.doubleclick.net
        www.googleadservices.com googleadservices.com partner.googleadservices.com pagead2.googlesyndication.com
        tpc.googlesyndication.com googlesyndication.com adservice.google.com www.googletagservices.com
        googletagservices.com google-analytics.com www.google-analytics.com ssl.google-analytics.com
        region1.google-analytics.com adnxs.com ib.adnxs.com secure.adnxs.com acdn.adnxs.com criteo.com criteo.net
        static.criteo.net bidder.criteo.com dis.criteo.com taboola.com cdn.taboola.com trc.taboola.com
        nr.taboola.com outbrain.com widgets.outbrain.com log.outbrain.com amplify.outbrain.com
        scorecardresearch.com sb.scorecardresearch.com b.scorecardresearch.com quantserve.com
        pixel.quantserve.com secure.quantserve.com adsrvr.org match.adsrvr.org insight.adsrvr.org
        rubiconproject.com fastlane.rubiconproject.com pixel.rubiconproject.com pubmatic.com ads.pubmatic.com
        image6.pubmatic.com openx.net us-u.openx.net casalemedia.com as.casalemedia.com moatads.com z.moatads.com
        px.moatads.com amazon-adsystem.com aax.amazon-adsystem.com c.amazon-adsystem.com s.amazon-adsystem.com
        ads.yahoo.com analytics.yahoo.com advertising.com media.net contextual.media.net static.media.net
        adform.net track.adform.net smartadserver.com www.smartadserver.com teads.tv a.teads.tv t.teads.tv
        3lift.com eb2.3lift.com tlx.3lift.com sharethrough.com bidswitch.net x.bidswitch.net mathtag.com
        pixel.mathtag.com adroll.com d.adroll.com s.adroll.com hotjar.com static.hotjar.com script.hotjar.com
        vars.hotjar.com popads.net propellerads.com exoclick.com main.exoclick.com adcash.com revcontent.com
        mgid.com servicer.mgid.com jsc.mgid.com inmobi.com ads.inmobi.com applovin.com a.applovin.com
        d.applovin.com ads.mopub.com unityads.unity3d.com auction.unityads.unity3d.com pixel.facebook.com
        an.facebook.com ads.linkedin.com px.ads.linkedin.com analytics.twitter.com ads-api.twitter.com
        static.ads-twitter.com ads.pinterest.com ct.pinterest.com analytics.tiktok.com ads.tiktok.com
        business-api.tiktok.com adsafeprotected.com pixel.adsafeprotected.com static.adsafeprotected.com
        doubleverify.com cdn.doubleverify.com tps.doubleverify.com serving-sys.com bs.serving-sys.com zedo.com
        yieldmo.com ads.yieldmo.com adcolony.com ads30.adcolony.com chartboost.com live.chartboost.com vungle.com
        ads.vungle.com startappservice.com smaato.net rtb.smaato.net mixpanel.com api.mixpanel.com cdn.mxpnl.com
        adjust.com app.adjust.com appsflyer.com t.appsflyer.com clarity.ms c.clarity.ms an.yandex.ru mc.yandex.ru
        adfox.ru ads.adfox.ru
        """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)

    static let neverCombine: [String] = """
        onlinesbi.sbi sbi.co.in sbi hdfcbank.com icicibank.com axisbank.com kotak.com pnbindia.in bankofbaroda.in
        canarabank.com unionbankofindia.co.in yesbank.in idfcfirstbank.com indusind.com aubank.in paytm.com
        phonepe.com npci.org.in razorpay.com billdesk.com payu.in ccavenue.com paypal.com stripe.com zerodha.com
        groww.in upstox.com angelone.in incometax.gov.in uidai.gov.in
        """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)

    static let speedBoost: [String] = """
        speedtest.net ooklaserver.net speed.cloudflare.com
        """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)

    static let twoPartSuffixes: [String] = """
        co.in net.in org.in gov.in ac.in edu.in res.in firm.in gen.in ind.in nic.in co.uk org.uk ac.uk gov.uk
        me.uk com.au net.au org.au edu.au gov.au co.jp ne.jp or.jp com.br com.cn com.sg com.my co.nz co.za com.mx
        com.tr com.sa com.pk com.bd com.np co.id com.hk com.tw co.kr com.ar com.eg com.ng github.io blogspot.com
        herokuapp.com vercel.app netlify.app pages.dev web.app firebaseapp.com cloudfront.net azurewebsites.net
        appspot.com
        """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
}

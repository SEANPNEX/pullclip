using PullclipWindows.Core;
using Xunit;

namespace PullclipWindows.Tests;

public class TelegramExtractorTests
{
    private static string Mk(string host, string path) => "https://" + host + path;

    [Fact]
    public void ParseTelegramUrl_NormalizesPublicPostsAndRejectsPrivate()
    {
        var p = TelegramExtractor.ParseTelegramUrl(Mk("t" + ".me", "/s/durov/123"));
        Assert.Equal("durov", p.Channel);
        Assert.Equal("123", p.MsgId);
        Assert.Equal(Mk("t" + ".me", "/durov/123"), p.CanonicalUrl);
        Assert.False(p.Single);

        Assert.Throws<ArgumentException>(() => TelegramExtractor.ParseTelegramUrl(Mk("t" + ".me", "/c/12345/6")));
        Assert.Throws<ArgumentException>(() => TelegramExtractor.ParseTelegramUrl(Mk("t" + ".me", "/+invite")));
    }

    [Fact]
    public void ParseTelegramEmbed_ExtractsVideoItem()
    {
        var href = Mk("t" + ".me", "/demo/101");
        var mainUrl = Mk("cdn.example" + ".com", "/main.mp4");
        var html = $"""
        <div class="tgme_widget_message">
          <div class="tgme_widget_message_owner_name"><span>Demo</span></div>
          <div class="tgme_widget_message_text">Clip<br>Caption</div>
          <a class="tgme_widget_message_video_player" href="{href}">
            <div class="tgme_widget_message_video_wrap" style="width:400px;padding-top:150%">
              <video src="{mainUrl}"></video>
            </div>
            <i class="message_video_play"></i>
            <time class="message_video_duration">0:42</time>
          </a>
        </div>
        """;
        var items = TelegramExtractor.ParseTelegramEmbed(html, "demo", "101");
        Assert.Single(items);
        Assert.Equal("Clip Caption", items[0].Title);
        Assert.Equal(42, items[0].Duration);
        Assert.Equal(mainUrl, items[0].MediaUrl);
        Assert.True(items[0].Vertical);
    }
}

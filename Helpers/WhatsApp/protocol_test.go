package main

import (
	"encoding/json"
	"strings"
	"testing"
	"time"

	"go.mau.fi/whatsmeow/proto/waE2E"
	"go.mau.fi/whatsmeow/types"
	"go.mau.fi/whatsmeow/types/events"
	"google.golang.org/protobuf/proto"
)

var (
	me     = Self{Phone: types.NewJID("919845012345", types.DefaultUserServer), LID: types.NewJID("12345678901234", types.HiddenUserServer)}
	priya  = types.NewJID("919800000001", types.DefaultUserServer)
	family = types.NewJID("120363000000000001", types.GroupServer)
	sentAt = time.Date(2026, 12, 11, 18, 30, 0, 0, time.UTC)
)

func incoming(chat, sender types.JID, message *waE2E.Message) *events.Message {
	return &events.Message{
		Info: types.MessageInfo{
			MessageSource: types.MessageSource{Chat: chat, Sender: sender, IsGroup: chat.Server == types.GroupServer},
			ID:            "3EB0ABC",
			PushName:      "Priya",
			Timestamp:     sentAt,
		},
		Message: message,
	}
}

func text(words string) *waE2E.Message { return &waE2E.Message{Conversation: proto.String(words)} }

func TestATextFromSomeoneComesThrough(t *testing.T) {
	message, ok := messageFrom(incoming(priya, priya, text("  Reached?  ")), me, false)
	if !ok {
		t.Fatal("a text should come through")
	}
	want := Message{ID: "3EB0ABC", Chat: "919800000001@s.whatsapp.net", Sender: "919800000001@s.whatsapp.net", SenderName: "Priya",
		Kind: "text", Text: "Reached?", Time: sentAt.Unix()}
	if message != want {
		t.Fatalf("got %+v, want %+v", message, want)
	}
}

func TestPhotosVoiceNotesAndOtherKinds(t *testing.T) {
	cases := []struct {
		message *waE2E.Message
		kind    string
		text    string
	}{
		{&waE2E.Message{ImageMessage: &waE2E.ImageMessage{Caption: proto.String("Look!")}}, "photo", "Look!"},
		{&waE2E.Message{ImageMessage: &waE2E.ImageMessage{}}, "photo", ""},
		{&waE2E.Message{AudioMessage: &waE2E.AudioMessage{PTT: proto.Bool(true)}}, "voice", ""},
		{&waE2E.Message{AudioMessage: &waE2E.AudioMessage{}}, "audio", ""},
		{&waE2E.Message{VideoMessage: &waE2E.VideoMessage{Caption: proto.String("clip")}}, "video", "clip"},
		{&waE2E.Message{DocumentMessage: &waE2E.DocumentMessage{FileName: proto.String("ticket.pdf")}}, "document", "ticket.pdf"},
		{&waE2E.Message{StickerMessage: &waE2E.StickerMessage{}}, "sticker", ""},
		{&waE2E.Message{LocationMessage: &waE2E.LocationMessage{Name: proto.String("Cafe")}}, "location", "Cafe"},
		{&waE2E.Message{ContactMessage: &waE2E.ContactMessage{DisplayName: proto.String("Rahul")}}, "contact", "Rahul"},
		{&waE2E.Message{ExtendedTextMessage: &waE2E.ExtendedTextMessage{Text: proto.String("link https://x.y")}}, "text", "link https://x.y"},
	}
	for _, c := range cases {
		message, ok := messageFrom(incoming(priya, priya, c.message), me, false)
		if !ok || message.Kind != c.kind || message.Text != c.text {
			t.Errorf("got %v %q %q, want %q %q", ok, message.Kind, message.Text, c.kind, c.text)
		}
	}
}

func TestWhatCaseNeverShowsIsLeftOut(t *testing.T) {
	reaction := &waE2E.Message{ReactionMessage: &waE2E.ReactionMessage{Text: proto.String("👍")}}
	protocol := &waE2E.Message{ProtocolMessage: &waE2E.ProtocolMessage{}}
	channel := types.NewJID("120363000000000009", types.NewsletterServer)
	for name, event := range map[string]*events.Message{
		"status":   incoming(types.StatusBroadcastJID, priya, text("my status")),
		"channel":  incoming(channel, channel, text("news")),
		"reaction": incoming(priya, priya, reaction),
		"protocol": incoming(priya, priya, protocol),
		"empty":    incoming(priya, priya, &waE2E.Message{}),
		"nil":      incoming(priya, priya, nil),
	} {
		if _, ok := messageFrom(event, me, false); ok {
			t.Errorf("%s should be left out", name)
		}
	}
	edit := incoming(priya, priya, text("fixed typo"))
	edit.IsEdit = true
	if _, ok := messageFrom(edit, me, false); ok {
		t.Error("an edit should be left out")
	}
}

func TestMentionsAndRepliesFindTheUserByNumberOrLID(t *testing.T) {
	withContext := func(context *waE2E.ContextInfo) *waE2E.Message {
		return &waE2E.Message{ExtendedTextMessage: &waE2E.ExtendedTextMessage{Text: proto.String("@you look"), ContextInfo: context}}
	}
	byNumber, _ := messageFrom(incoming(family, priya, withContext(&waE2E.ContextInfo{MentionedJID: []string{me.Phone.String()}})), me, false)
	byLID, _ := messageFrom(incoming(family, priya, withContext(&waE2E.ContextInfo{MentionedJID: []string{"someone@s.whatsapp.net", me.LID.String()}})), me, false)
	other, _ := messageFrom(incoming(family, priya, withContext(&waE2E.ContextInfo{MentionedJID: []string{"919811111111@s.whatsapp.net"}})), me, false)
	if !byNumber.MentionsMe || !byLID.MentionsMe || other.MentionsMe {
		t.Errorf("mentions: number %v, lid %v, other %v", byNumber.MentionsMe, byLID.MentionsMe, other.MentionsMe)
	}
	if !byNumber.IsGroup {
		t.Error("a group message should say so")
	}
	reply, _ := messageFrom(incoming(family, priya, withContext(&waE2E.ContextInfo{StanzaID: proto.String("old"), Participant: proto.String(me.LID.String())})), me, false)
	replyToOther, _ := messageFrom(incoming(family, priya, withContext(&waE2E.ContextInfo{StanzaID: proto.String("old"), Participant: proto.String(priya.String())})), me, false)
	if !reply.RepliesToMe || replyToOther.RepliesToMe {
		t.Errorf("replies: to me %v, to other %v", reply.RepliesToMe, replyToOther.RepliesToMe)
	}
	photoReply, _ := messageFrom(incoming(family, priya, &waE2E.Message{ImageMessage: &waE2E.ImageMessage{ContextInfo: &waE2E.ContextInfo{StanzaID: proto.String("x"), Participant: proto.String(me.Phone.String())}}}), me, false)
	if !photoReply.RepliesToMe {
		t.Error("a photo can reply to the user too")
	}
}

func TestOwnMessagesAndMutedChatsAreMarked(t *testing.T) {
	event := incoming(priya, me.Phone, text("On my way"))
	event.Info.IsFromMe = true
	message, ok := messageFrom(event, me, true)
	if !ok || !message.FromMe || !message.Muted {
		t.Errorf("got %+v", message)
	}
}

func TestADeviceSuffixIsDropped(t *testing.T) {
	sender := types.JID{User: "919800000001", Device: 3, Server: types.DefaultUserServer}
	message, _ := messageFrom(incoming(priya, sender, text("hi")), me, false)
	if message.Sender != "919800000001@s.whatsapp.net" {
		t.Errorf("sender %q", message.Sender)
	}
}

func TestBadAddressesNeverMatchTheUser(t *testing.T) {
	for _, address := range []string{"", "nonsense", "@s.whatsapp.net", "::"} {
		if me.is(address) {
			t.Errorf("%q matched", address)
		}
	}
	if (Self{}).is("919845012345@s.whatsapp.net") {
		t.Error("an empty self matches nobody")
	}
}

func TestEventsAreOneLineOfJSON(t *testing.T) {
	var out strings.Builder
	w := &writer{encoder: json.NewEncoder(&out)}
	w.send(Event{Event: "qr", Code: "2@abc,def"})
	w.send(Event{Event: "message", Message: &Message{ID: "1", Chat: "c", Sender: "s", Kind: "text", Text: "line one\nline two", Time: 1}})
	lines := strings.Split(strings.TrimSpace(out.String()), "\n")
	if len(lines) != 2 {
		t.Fatalf("got %d lines: %q", len(lines), out.String())
	}
	if lines[0] != `{"event":"qr","code":"2@abc,def"}` {
		t.Errorf("qr line %s", lines[0])
	}
	var back Event
	if err := json.Unmarshal([]byte(lines[1]), &back); err != nil || back.Message.Text != "line one\nline two" {
		t.Errorf("message line didn't round-trip: %v %+v", err, back)
	}
}

func TestPhoneNumber(t *testing.T) {
	if phoneNumber(nil) != "" || phoneNumber(&types.JID{}) != "" {
		t.Error("no account has no number")
	}
	jid := types.NewJID("919845012345", types.DefaultUserServer)
	if phoneNumber(&jid) != "+919845012345" {
		t.Errorf("got %s", phoneNumber(&jid))
	}
}

func TestAPrivateChatNamedByItsHiddenIDUsesTheNumber(t *testing.T) {
	devansh := types.NewJID("919811111111", types.DefaultUserServer)
	hidden := types.NewJID("98765432109876", types.HiddenUserServer)

	fromThem := incoming(hidden, hidden, text("Reached"))
	fromThem.Info.SenderAlt = devansh
	message, _ := messageFrom(fromThem, me, false)
	if message.Chat != devansh.String() || message.Sender != devansh.String() || message.ChatLID != hidden.String() {
		t.Errorf("their message: chat %s sender %s lid %s", message.Chat, message.Sender, message.ChatLID)
	}

	fromMe := incoming(hidden, me.LID, text("On my way"))
	fromMe.Info.IsFromMe = true
	fromMe.Info.RecipientAlt = devansh
	mine, _ := messageFrom(fromMe, me, false)
	if mine.Chat != devansh.String() {
		t.Errorf("my message went to chat %s", mine.Chat)
	}

	unknown, _ := messageFrom(incoming(hidden, hidden, text("hi")), me, false)
	if unknown.Chat != hidden.String() || unknown.ChatLID != "" {
		t.Errorf("with no number known the hidden id stays, got %s / %s", unknown.Chat, unknown.ChatLID)
	}
	plain, _ := messageFrom(incoming(priya, priya, text("hi")), me, false)
	if plain.ChatLID != "" {
		t.Errorf("a chat by number has no hidden id to report, got %s", plain.ChatLID)
	}
}

func TestAGroupKeepsItsOwnIDButItsSenderGetsANumber(t *testing.T) {
	hidden := types.NewJID("98765432109876", types.HiddenUserServer)
	event := incoming(family, hidden, text("hello all"))
	event.Info.SenderAlt = priya
	message, _ := messageFrom(event, me, false)
	if message.Chat != family.String() || message.Sender != priya.String() || message.ChatLID != "" {
		t.Errorf("chat %s sender %s lid %s", message.Chat, message.Sender, message.ChatLID)
	}
}

func TestPreferPhoneOnlySwapsAHiddenIDForANumber(t *testing.T) {
	hidden := types.NewJID("98765432109876", types.HiddenUserServer)
	device := types.JID{User: "919800000001", Device: 2, Server: types.DefaultUserServer}
	cases := []struct{ jid, alt, want types.JID }{
		{hidden, priya, priya},
		{hidden, device, priya},
		{hidden, types.JID{}, hidden},
		{hidden, hidden, hidden},
		{priya, hidden, priya},
		{family, priya, family},
	}
	for _, c := range cases {
		if got := preferPhone(c.jid, c.alt); got != c.want {
			t.Errorf("preferPhone(%s, %s) = %s, want %s", c.jid, c.alt, got, c.want)
		}
	}
}

package main

import (
	"strings"

	"go.mau.fi/whatsmeow/proto/waE2E"
	"go.mau.fi/whatsmeow/types"
	"go.mau.fi/whatsmeow/types/events"
)

// Case talks to this helper in JSON lines: one command per line on stdin, one event per line on stdout.

type Command struct {
	Cmd  string `json:"cmd"`
	ID   string `json:"id,omitempty"`
	Chat string `json:"chat,omitempty"`
	Text string `json:"text,omitempty"`
}

type Event struct {
	Event    string    `json:"event"`
	Code     string    `json:"code,omitempty"`
	Number   string    `json:"number,omitempty"`
	Reason   string    `json:"reason,omitempty"`
	ID       string    `json:"id,omitempty"`
	Message  *Message  `json:"message,omitempty"`
	Contacts []Contact `json:"contacts,omitempty"`
}

type Message struct {
	ID          string `json:"id"`
	Chat        string `json:"chat"`
	ChatName    string `json:"chatName,omitempty"`
	ChatLID     string `json:"chatLid,omitempty"` // the hidden id the chat came under, when it was swapped for the number
	Sender      string `json:"sender"`
	SenderName  string `json:"senderName,omitempty"`
	IsGroup     bool   `json:"isGroup"`
	FromMe      bool   `json:"fromMe"`
	MentionsMe  bool   `json:"mentionsMe"`
	RepliesToMe bool   `json:"repliesToMe"`
	Kind        string `json:"kind"`
	Text        string `json:"text,omitempty"`
	Time        int64  `json:"time"`
	Muted       bool   `json:"muted"`
}

// Self is the linked account: its phone-number address and its LID, since groups can name the user by either.
type Self struct {
	Phone types.JID
	LID   types.JID
}

func (self Self) is(address string) bool {
	jid, err := types.ParseJID(address)
	if err != nil || jid.User == "" {
		return false
	}
	return jid.User == self.Phone.User || jid.User == self.LID.User
}

// messageFrom turns an incoming or own message into what Case needs, or reports false for what Case never shows:
// statuses, channels, reactions, edits and other protocol messages.
func messageFrom(event *events.Message, self Self, muted bool) (Message, bool) {
	info := event.Info
	if info.Chat == types.StatusBroadcastJID || info.Chat.Server == types.NewsletterServer || info.Chat.IsBroadcastList() {
		return Message{}, false
	}
	if event.IsEdit {
		return Message{}, false
	}
	kind, text, context := describe(event.Message)
	if kind == "" {
		return Message{}, false
	}
	chat := chatOf(info)
	message := Message{
		ID:         info.ID,
		Chat:       chat.String(),
		Sender:     preferPhone(info.Sender, info.SenderAlt).String(),
		SenderName: strings.TrimSpace(info.PushName),
		IsGroup:    info.IsGroup,
		FromMe:     info.IsFromMe,
		Kind:       kind,
		Text:       strings.TrimSpace(text),
		Time:       info.Timestamp.Unix(),
		Muted:      muted,
	}
	if info.Chat.Server == types.HiddenUserServer && chat.Server == types.DefaultUserServer {
		message.ChatLID = info.Chat.ToNonAD().String()
	}
	if context != nil {
		for _, mentioned := range context.GetMentionedJID() {
			if self.is(mentioned) {
				message.MentionsMe = true
			}
		}
		message.RepliesToMe = context.GetStanzaID() != "" && self.is(context.GetParticipant())
	}
	return message, true
}

// chatOf is the chat a message belongs to. WhatsApp often names a private chat by the other person's hidden id (a
// LID) instead of their number, so the number is used when the message carries it: that's the chat Case sends to
// and finds people by.
func chatOf(info types.MessageInfo) types.JID {
	if info.IsGroup {
		return info.Chat.ToNonAD()
	}
	alt := info.SenderAlt
	if info.IsFromMe {
		alt = info.RecipientAlt
	}
	return preferPhone(info.Chat, alt)
}

// preferPhone gives the phone-number address for a hidden id when one is known, and leaves anything else as it is.
func preferPhone(jid, alt types.JID) types.JID {
	if jid.Server == types.HiddenUserServer && alt.Server == types.DefaultUserServer && alt.User != "" {
		return alt.ToNonAD()
	}
	return jid.ToNonAD()
}

// describe says what kind of message it is, its words, and the context that holds mentions and the quoted reply.
func describe(message *waE2E.Message) (kind, text string, context *waE2E.ContextInfo) {
	switch {
	case message == nil:
		return "", "", nil
	case message.GetConversation() != "":
		return "text", message.GetConversation(), nil
	case message.ExtendedTextMessage != nil:
		extended := message.GetExtendedTextMessage()
		return "text", extended.GetText(), extended.GetContextInfo()
	case message.ImageMessage != nil:
		image := message.GetImageMessage()
		return "photo", image.GetCaption(), image.GetContextInfo()
	case message.AudioMessage != nil:
		audio := message.GetAudioMessage()
		if audio.GetPTT() {
			return "voice", "", audio.GetContextInfo()
		}
		return "audio", "", audio.GetContextInfo()
	case message.VideoMessage != nil:
		video := message.GetVideoMessage()
		return "video", video.GetCaption(), video.GetContextInfo()
	case message.DocumentMessage != nil:
		document := message.GetDocumentMessage()
		return "document", firstNonEmpty(document.GetCaption(), document.GetFileName()), document.GetContextInfo()
	case message.StickerMessage != nil:
		return "sticker", "", message.GetStickerMessage().GetContextInfo()
	case message.LocationMessage != nil:
		return "location", message.GetLocationMessage().GetName(), message.GetLocationMessage().GetContextInfo()
	case message.ContactMessage != nil:
		return "contact", message.GetContactMessage().GetDisplayName(), message.GetContactMessage().GetContextInfo()
	default:
		return "", "", nil
	}
}

func firstNonEmpty(values ...string) string {
	for _, value := range values {
		if strings.TrimSpace(value) != "" {
			return value
		}
	}
	return ""
}

// phoneNumber shows the linked account as "+<digits>".
func phoneNumber(jid *types.JID) string {
	if jid == nil || jid.User == "" {
		return ""
	}
	return "+" + jid.User
}

package main

import (
	"context"
	"sort"
	"strings"
	"sync"
	"time"

	"go.mau.fi/whatsmeow"
	"go.mau.fi/whatsmeow/types"
)

type Contact struct {
	Chat    string `json:"chat"`
	Name    string `json:"name"`
	Number  string `json:"number,omitempty"`
	IsGroup bool   `json:"isGroup,omitempty"`
}

// names knows what to call people and groups: people by the name in the phone's address book (synced by WhatsApp),
// then the name they gave themselves; groups by their subject.
type names struct {
	client *whatsmeow.Client

	mu     sync.Mutex
	groups map[types.JID]string
}

func newNames(client *whatsmeow.Client) *names {
	return &names{client: client, groups: map[types.JID]string{}}
}

// contactName picks the best name WhatsApp has for someone.
func contactName(info types.ContactInfo) string {
	return bestName([]types.ContactInfo{info}, "")
}

// phoneFor turns a LID into the phone-number address it stands for, when WhatsApp has told us.
func (n *names) phoneFor(ctx context.Context, jid types.JID) types.JID {
	if jid.Server != types.HiddenUserServer {
		return jid
	}
	if phone, err := n.client.Store.LIDs.GetPNForLID(ctx, jid); err == nil && !phone.IsEmpty() {
		return phone
	}
	return jid
}

// person names someone the way the user's phone does. One person can be on record twice, under their hidden id and
// under their number, and often only the number's record has the name from the address book.
func (n *names) person(ctx context.Context, jid types.JID, pushName string) string {
	var records []types.ContactInfo
	for _, address := range []types.JID{jid.ToNonAD(), n.phoneFor(ctx, jid.ToNonAD())} {
		if info, err := n.client.Store.Contacts.GetContact(ctx, address); err == nil && info.Found {
			records = append(records, info)
		}
	}
	return bestName(records, pushName)
}

// bestName prefers the address book's name over the name people gave themselves, across all of their records.
func bestName(records []types.ContactInfo, pushName string) string {
	for _, pick := range []func(types.ContactInfo) string{
		func(info types.ContactInfo) string { return info.FullName },
		func(info types.ContactInfo) string { return info.FirstName },
		func(info types.ContactInfo) string { return info.BusinessName },
		func(info types.ContactInfo) string { return info.PushName },
	} {
		for _, info := range records {
			if name := strings.TrimSpace(pick(info)); name != "" {
				return name
			}
		}
	}
	return strings.TrimSpace(pushName)
}

func (n *names) group(ctx context.Context, jid types.JID) string {
	n.mu.Lock()
	name, known := n.groups[jid]
	n.mu.Unlock()
	if known {
		return name
	}
	// Groups load once at connect; one Case hasn't heard of yet is asked for, briefly, since this runs while
	// WhatsApp waits to hand over the next message.
	ask, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	if info, err := n.client.GetGroupInfo(ask, jid); err == nil {
		n.setGroup(jid, info.Name)
		return info.Name
	}
	return ""
}

func (n *names) setGroup(jid types.JID, name string) {
	n.mu.Lock()
	defer n.mu.Unlock()
	n.groups[jid] = strings.TrimSpace(name)
}

func (n *names) loadGroups(ctx context.Context) {
	groups, err := n.client.GetJoinedGroups(ctx)
	if err != nil {
		return
	}
	for _, group := range groups {
		n.setGroup(group.JID, group.Name)
	}
}

// everyone lists the people with a name and the groups the user is in, people first, each sorted by name.
func (n *names) everyone(ctx context.Context) []Contact {
	n.loadGroups(ctx)
	contacts, _ := n.client.Store.Contacts.GetAllContacts(ctx)
	n.mu.Lock()
	groups := make(map[types.JID]string, len(n.groups))
	for jid, name := range n.groups {
		groups[jid] = name
	}
	n.mu.Unlock()
	return directory(contacts, groups)
}

// directory builds the list from what the store and the groups say; it's apart so it can be tested without WhatsApp.
func directory(contacts map[types.JID]types.ContactInfo, groups map[types.JID]string) []Contact {
	var people, chats []Contact
	for jid, info := range contacts {
		name := contactName(info)
		if name == "" || jid.Server != types.DefaultUserServer {
			continue
		}
		people = append(people, Contact{Chat: jid.String(), Name: name, Number: "+" + jid.User})
	}
	for jid, name := range groups {
		if name == "" {
			continue
		}
		chats = append(chats, Contact{Chat: jid.String(), Name: name, IsGroup: true})
	}
	byName := func(list []Contact) {
		sort.Slice(list, func(i, j int) bool {
			if list[i].Name != list[j].Name {
				return list[i].Name < list[j].Name
			}
			return list[i].Chat < list[j].Chat
		})
	}
	byName(people)
	byName(chats)
	return append(people, chats...)
}

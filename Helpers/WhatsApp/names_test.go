package main

import (
	"fmt"
	"os"
	"path/filepath"
	"testing"

	"go.mau.fi/whatsmeow/types"
)

func TestTheBestNameWins(t *testing.T) {
	cases := []struct {
		info types.ContactInfo
		want string
	}{
		{types.ContactInfo{FullName: "Priya Sharma", FirstName: "Priya", PushName: "PS ✨"}, "Priya Sharma"},
		{types.ContactInfo{FirstName: "Priya", PushName: "PS"}, "Priya"},
		{types.ContactInfo{BusinessName: "Airtel", PushName: "airtel"}, "Airtel"},
		{types.ContactInfo{PushName: "  Rahul  "}, "Rahul"},
		{types.ContactInfo{FullName: "   ", PushName: "Rahul"}, "Rahul"},
		{types.ContactInfo{}, ""},
	}
	for _, c := range cases {
		if got := contactName(c.info); got != c.want {
			t.Errorf("%+v: got %q, want %q", c.info, got, c.want)
		}
	}
}

// The hidden id's record often has only the name people gave themselves; the number's record has the address book's.
func TestTheAddressBookNameWinsAcrossBothRecords(t *testing.T) {
	hidden := types.ContactInfo{Found: true, PushName: "Sunita K"}
	number := types.ContactInfo{Found: true, FullName: "Mum", PushName: "Sunita K"}
	cases := []struct {
		records []types.ContactInfo
		push    string
		want    string
	}{
		{[]types.ContactInfo{hidden, number}, "Sunita K", "Mum"},
		{[]types.ContactInfo{number, hidden}, "Sunita K", "Mum"},
		{[]types.ContactInfo{hidden, {Found: true, FirstName: "Sunita"}}, "", "Sunita"},
		{[]types.ContactInfo{hidden, {Found: true, BusinessName: "Kumar Stores"}}, "", "Kumar Stores"},
		{[]types.ContactInfo{hidden}, "Sunita K", "Sunita K"},
		{nil, "  Sunita K ", "Sunita K"},
		{nil, "", ""},
	}
	for _, c := range cases {
		if got := bestName(c.records, c.push); got != c.want {
			t.Errorf("%+v: got %q, want %q", c.records, got, c.want)
		}
	}
}

func TestTheDirectoryListsNamedPeopleThenGroups(t *testing.T) {
	priya := types.NewJID("919800000001", types.DefaultUserServer)
	rahul := types.NewJID("919800000002", types.DefaultUserServer)
	nameless := types.NewJID("919800000003", types.DefaultUserServer)
	lid := types.NewJID("123456789", types.HiddenUserServer)
	family := types.NewJID("120363000000000001", types.GroupServer)
	office := types.NewJID("120363000000000002", types.GroupServer)
	contacts := map[types.JID]types.ContactInfo{
		rahul:    {Found: true, FullName: "Rahul"},
		priya:    {Found: true, FullName: "Priya Sharma"},
		nameless: {Found: true},
		lid:      {Found: true, PushName: "Someone in a group"},
	}
	groups := map[types.JID]string{office: "Office", family: "Family", types.NewJID("120363000000000003", types.GroupServer): ""}
	got := directory(contacts, groups)
	want := []Contact{
		{Chat: priya.String(), Name: "Priya Sharma", Number: "+919800000001"},
		{Chat: rahul.String(), Name: "Rahul", Number: "+919800000002"},
		{Chat: family.String(), Name: "Family", IsGroup: true},
		{Chat: office.String(), Name: "Office", IsGroup: true},
	}
	if fmt.Sprint(got) != fmt.Sprint(want) {
		t.Fatalf("got %+v\nwant %+v", got, want)
	}
}

func TestAThousandContactsStaySortedAndWhole(t *testing.T) {
	contacts := map[types.JID]types.ContactInfo{}
	for i := 0; i < 1000; i++ {
		contacts[types.NewJID(fmt.Sprintf("9198%08d", i), types.DefaultUserServer)] = types.ContactInfo{Found: true, FullName: fmt.Sprintf("Person %04d", 999-i)}
	}
	got := directory(contacts, nil)
	if len(got) != 1000 {
		t.Fatalf("got %d", len(got))
	}
	for i := 1; i < len(got); i++ {
		if got[i-1].Name > got[i].Name {
			t.Fatalf("not sorted at %d: %q > %q", i, got[i-1].Name, got[i].Name)
		}
	}
}

func TestTwoPeopleWithTheSameNameAreBothKept(t *testing.T) {
	one, two := types.NewJID("911", types.DefaultUserServer), types.NewJID("912", types.DefaultUserServer)
	got := directory(map[types.JID]types.ContactInfo{two: {FullName: "Mom"}, one: {FullName: "Mom"}}, nil)
	if len(got) != 2 || got[0].Chat != one.String() || got[1].Chat != two.String() {
		t.Fatalf("got %+v", got)
	}
}

func TestForgettingTheSessionRemovesItsFilesAndNothingElse(t *testing.T) {
	folder := t.TempDir()
	for _, name := range []string{sessionFile, sessionFile + "-wal", sessionFile + "-shm", "lock", "other.txt"} {
		if err := os.WriteFile(filepath.Join(folder, name), []byte("x"), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	forgetSession(folder)
	forgetSession(folder)
	left, _ := os.ReadDir(folder)
	var names []string
	for _, entry := range left {
		names = append(names, entry.Name())
	}
	if fmt.Sprint(names) != "[lock other.txt]" {
		t.Errorf("left %v", names)
	}
}

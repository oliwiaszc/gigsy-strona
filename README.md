<p align="center"><img src="logo.png" alt="Logo gigsy" width="420"></p>

# gigsy

**Drobne zlecenia w okolicy dla młodzieży w wieku 15–18 lat.**

## Skąd ten projekt

gigsy to projekt naszego uczniowskiego miniprzedsiębiorstwa. Działamy w programie [Młodzieżowe miniprzedsiębiorstwo](https://miniprzedsiebiorstwo.junior.org.pl/pl/o-programie) Fundacji Młodzieżowej Przedsiębiorczości. W tym programie uczniowie liceów i techników przez cały rok szkolny prowadzą w szkole prawdziwą, małą firmę, pod opieką nauczyciela i konsultanta z biznesu. Na koniec firmy mogą stanąć do konkursu „Miniprzedsiębiorstwo Roku”. Najpierw oceniany jest raport z działalności, a w finale spot reklamowy, prezentacja biznesowa, rozmowa z jury i sprzedaż na stoisku.


## Jaki problem rozwiązujemy

Wielu nastolatków chce zarobić na swoje cele: wyjazd, sprzęt, kurs. W wieku 15–17 lat trudno jednak o pierwszą pracę, a duże portale z ogłoszeniami nie są pomyślane ani dla nich, ani dla ich rodziców.

Z drugiej strony są sąsiedzi, którzy potrzebują drobnej pomocy na godzinę czy dwie. Ktoś musi wyprowadzić psa, zrobić zakupy, pomóc młodszemu dziecku w lekcjach, zagrabić liście albo pokazać, jak działa nowy telefon. Tacy ludzie często nie wiedzą, gdzie szukać kogoś zaufanego z okolicy.

gigsy łączy te dwie grupy. Działa jak osiedlowa tablica ogłoszeń z karteczkami do oderwania, tylko w formie nowoczesnej strony.

## Jak to działa

Na stronie głównej wybierasz, kim jesteś.

**„Chcę dorobić”, dla osób w wieku 15–18 lat:**
- przeglądasz zlecenia dodane przez dorosłych i filtrujesz je po wieku, kategorii i mieście,
- klikasz **„Zgłoś się”** przy zleceniu, które Ci pasuje,
- albo dodajesz własną ofertę: w czym możesz pomóc, w jakie dni i za ile.

**„Szukam pomocy”, dla osób dorosłych:**
- przeglądasz oferty młodych pomocników i filtrujesz je po wieku, kategorii i mieście,
- klikasz **„Zaproponuj zadanie”** przy wybranej osobie,
- albo dodajesz własne zlecenie z opisem, terminem, kwotą i minimalnym wiekiem pomocnika.

**Kategorie:** zwierzaki, korepetycje, pomoc przy dzieciach, dom i ogród, zakupy i sprawy, telefon i komputer, pomoc dla nauczyciela, wydarzenia.

## Bezpieczeństwo

Serwis jest przede wszystkim dla osób niepełnoletnich, dlatego bezpieczeństwo jest jego podstawą, a nie dodatkiem.

- **Zgoda rodzica lub opiekuna.** Kto ma mniej niż 18 lat, przy dodawaniu oferty i przy zgłoszeniu podaje dane opiekuna i potwierdza, że opiekun wie i się zgadza. W gotowym serwisie opiekun dostaje e-mail z prośbą o potwierdzenie zgody i kopie wiadomości dotyczących dziecka.
- **Odpowiedni wiek do zadania.** Dorosły sam decyduje, od ilu lat jest zlecenie (od 15, 16, 17 albo tylko 18). Młodsza osoba nie zgłosi się do zlecenia dla starszych.
- **Tylko drobne, bezpieczne zadania.** Dorosły potwierdza, że jest pełnoletni, a zadanie jest lekkie, krótkie i odbywa się w ciągu dnia.
- **Bez numerów na widoku.** Publicznie widać tylko imię i pierwszą literę nazwiska. E-mail i telefon nie są pokazywane, a pierwszy kontakt odbywa się przez serwis.

## Co już mamy

- Gotowy wygląd strony z naszym logo i identyfikacją: czerń, fiolet, biały tekst.
- Stronę główną z wyborem ścieżki i najnowszymi ogłoszeniami.
- Listy zleceń i ofert z wyszukiwarką, filtrami (wiek, kategoria, miasto) i sortowaniem.
- Konta użytkowników. Ogłoszenia można przeglądać bez logowania, ale żeby dodać ogłoszenie albo się zgłosić, trzeba mieć konto: „Chcę dorobić” (15–18 lat) albo konto osoby dorosłej. Przy koncie osoby poniżej 18 lat podaje się dane rodzica lub opiekuna.
- Formularze dodawania ofert i zleceń. Dane osobowe biorą z konta, więc wpisuje się tylko treść ogłoszenia.
- Zakładkę „Moje konto” z listą własnych ogłoszeń i ich stanem (widoczne, czeka na sprawdzenie, odrzucone, zakończone). Ogłoszenie można poprawić, zakończyć albo usunąć. Można też usunąć całe konto.
- Automatyczny filtr treści i panel moderacji dla zespołu (szczegóły niżej).
- Okienka „Zgłoś się” i „Zaproponuj zadanie”. Nie da się zgłosić do zlecenia dla starszych osób.
- Szkielet podstron „O nas” i „Regulamin” do uzupełnienia.

Obecna wersja jest **testowa**. Zgłoszenia i propozycje nie są jeszcze nigdzie wysyłane, a zgoda opiekuna to na razie tylko deklaracja w formularzu (potwierdzanie przez opiekuna dopiero zaplanujemy).

## Trochę techniki

- Strona to jeden plik `index.html` z HTML, CSS i JavaScriptem, bez dodatkowych bibliotek. Do tego dochodzą `logo.png` (logo z napisem) i `icon.png` (sam znak, ikona w karcie przeglądarki).
- Działa na komputerze i telefonie, a układ dopasowuje się do szerokości ekranu.
- Podstrony przełączają się bez przeładowania, przez adresy typu `#mlodzi` czy `#dorosli-dodaj`.
- Planujemy hosting na **GitHub Pages**. Żeby ogłoszenia widzieli wszyscy, a wiadomości docierały do adresatów, strona potrzebuje jeszcze miejsca na dane po stronie serwera. To nasz kolejny krok.

**Jak uruchomić:** otwórz `index.html` w przeglądarce, wystarczy dwuklik.

## Do uzupełnienia

- Opis firmy i zespołu na podstronie „O nas”.
- Treść regulaminu, skonsultowana z nauczycielem-opiekunem.
- Nazwa szkoły w stopce.

## Zespół

| Imię i nazwisko | Funkcja |
|---|---|
| [do uzupełnienia] | prezes |
| [do uzupełnienia] | marketing |
| [do uzupełnienia] | finanse |
| [do uzupełnienia] | technologia / strona |

Szkoła: [do uzupełnienia] · Nauczyciel-opiekun: [do uzupełnienia] · Konsultant biznesowy: [do uzupełnienia]

Kontakt: [e-mail miniprzedsiębiorstwa] · [media społecznościowe]

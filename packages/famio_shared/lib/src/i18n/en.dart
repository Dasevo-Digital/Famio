/// English texts of the shared enums, catalogs and messages (key → text),
/// see [sharedTexts]. German is in the code itself.
const sharedEn = <String, String>{
  "Server|Eintrag nicht gefunden": "Entry not found",
  "Server|Keine Berechtigung": "Not permitted",
  "Server|Rückmeldung zur Zuständigkeit": "Assignment response",
  "Server|{name} übernimmt: {title}": "{name} will take care of: {title}",
  "Server|{name} kann nicht: {title}": "{name} cannot take care of: {title}",
  "Server|Neue Rückmeldung": "New response",
  "Server|Zusage noch offen": "Confirmation still pending",
  "Server|Bitte die Zuständigkeit bestätigen: {title}":
      "Please confirm your responsibility: {title}",
  "Server|Eine Zuständigkeit wartet auf deine Rückmeldung":
      "A responsibility awaits your response",
  "Vaccination|Meningokokken A, C, W, Y": "Meningococcus A, C, W, Y",
  "Server|Ungültiger Eintrag.": "Invalid record.",
  "Server|Kein Zugriff auf die angehängte Datei.":
      "No access to the attached file.",
  "Server|Unvollständige Dateiinhalte: {count}":
      "Incomplete file contents: {count}",
  "MemberRole.adult": "Adult",
  "MemberRole.child": "Child",
  "MemberRole.guest": "Guest",
  "MemberRole.service": "Service account",
  "ServiceAccess.full": "Read and change",
  "ServiceAccess.everyday": "Tick off and shopping",
  "ServiceAccess.readOnly": "Read only",
  "TwoFactorPolicy.admins": "Administrators",
  "TwoFactorPolicy.adults": "All adults",
  "TwoFactorPolicy.all": "All members",
  "GermanState.bw": "Baden-Württemberg",
  "GermanState.by": "Bavaria",
  "GermanState.be": "Berlin",
  "GermanState.bb": "Brandenburg",
  "GermanState.hb": "Bremen",
  "GermanState.hh": "Hamburg",
  "GermanState.he": "Hesse",
  "GermanState.mv": "Mecklenburg-Western Pomerania",
  "GermanState.ni": "Lower Saxony",
  "GermanState.nw": "North Rhine-Westphalia",
  "GermanState.rp": "Rhineland-Palatinate",
  "GermanState.sl": "Saarland",
  "GermanState.sn": "Saxony",
  "GermanState.st": "Saxony-Anhalt",
  "GermanState.sh": "Schleswig-Holstein",
  "GermanState.th": "Thuringia",
  "MilestoneArea.motor": "Movement",
  "MilestoneArea.fineMotor": "Hands & dexterity",
  "MilestoneArea.language": "Language",
  "MilestoneArea.thinking": "Thinking & understanding",
  "MilestoneArea.social": "Feelings & social",
  "MilestoneArea.selfCare": "Independence",
  "MilestoneArea.body": "Body",
  "MilestoneArea.senses": "Seeing & hearing",
  "MilestoneArea.puberty": "Puberty",
  "ChoreRepeat.once": "Once",
  "ChoreRepeat.daily": "Daily",
  "ChoreRepeat.weekly": "Once a week",
  "MoneyKind.allowance": "Pocket money",
  "MoneyKind.points": "Points exchanged",
  "MoneyKind.spent": "Spent",
  "MoneyKind.gift": "Gift",
  "MoneyKind.other": "Other",
  "ContactRole.pediatrician": "Pediatrician",
  "ContactRole.doctor": "Doctor",
  "ContactRole.dentist": "Dentist",
  "ContactRole.midwife": "Midwife",
  "ContactRole.clinic": "Hospital",
  "ContactRole.daycare": "Daycare",
  "ContactRole.school": "School",
  "ContactRole.babysitter": "Babysitter",
  "ContactRole.family": "Family & friends",
  "ContactRole.emergency": "Emergency service",
  "ContactRole.other": "Other",
  "DocumentCategory.identity": "IDs & passports",
  "DocumentCategory.health": "Health",
  "DocumentCategory.school": "School & daycare",
  "DocumentCategory.insurance": "Insurance",
  "DocumentCategory.finance": "Finances & taxes",
  "DocumentCategory.home": "House & home",
  "DocumentCategory.contracts": "Contracts",
  "DocumentCategory.photos": "Photos",
  "DocumentCategory.other": "Other",
  "PantryPlace.fridge": "Fridge",
  "PantryPlace.freezer": "Freezer",
  "PantryPlace.pantry": "Pantry",
  "PantryPlace.other": "Other",
  "LogKind.breast": "Breastfeeding",
  "LogKind.bottle": "Bottle",
  "LogKind.solids": "Solids",
  "LogKind.pumping": "Pumping",
  "LogKind.sleep": "Sleep",
  "LogKind.diaper": "Diaper",
  "LogKind.temperature": "Temperature",
  "LogKind.medication": "Medication",
  "LogKind.symptom": "Symptom",
  "LogKind.bath": "Bath",
  "LogKind.drink": "Drink",
  "LogKind.walk": "Walk",
  "BreastSide.left": "left",
  "BreastSide.right": "right",
  "MilkKind.breastMilk": "Breast milk",
  "MilkKind.formula": "Formula",
  "MilkKind.other": "Other",
  "DiaperKind.wet": "pee",
  "DiaperKind.dirty": "poo",
  "DiaperKind.both": "pee + poo",
  "StoolKind.hard": "hard",
  "StoolKind.formed": "formed",
  "StoolKind.soft": "soft",
  "StoolKind.watery": "diarrhoea",
  "DrinkKind.water": "Water",
  "DrinkKind.tea": "Tea",
  "DrinkKind.juice": "Juice",
  "DrinkKind.milk": "Milk",
  "DrinkKind.other": "Other",
  "StoolColor.yellow": "yellow",
  "StoolColor.green": "green",
  "StoolColor.brown": "brown",
  "StoolColor.black": "black",
  "StoolColor.red": "red",
  "StoolColor.pale": "pale/grey",
  "StoolAmount.little": "little",
  "StoolAmount.normal": "normal",
  "StoolAmount.much": "a lot",
  "WasteKind.residual": "Residual waste",
  "WasteKind.organic": "Organic waste",
  "WasteKind.paper": "Paper",
  "WasteKind.packaging": "Packaging",
  "WasteKind.glass": "Glass",
  "WasteKind.garden": "Garden waste",
  "WasteKind.bulky": "Bulky waste",
  "WasteKind.hazardous": "Hazardous waste",
  "WasteKind.other": "Collection",
  "MealSlot.breakfast": "Breakfast",
  "MealSlot.lunch": "Lunch",
  "MealSlot.dinner": "Dinner",
  "MealSlot.snack": "Snack",
  "DeadlineArea.car": "Car",
  "DeadlineArea.home": "House & home",
  "DeadlineArea.pet": "Pets",
  "DeadlineArea.contract": "Contracts & subscriptions",
  "DeadlinePreset|Handyvertrag": "Mobile contract",
  "DeadlinePreset|Kündigungsfrist meist 1 bis 3 Monate zum Ende der Laufzeit":
      "Notice period usually 1 to 3 months before the end of the term",
  "DeadlinePreset|Strom": "Electricity",
  "DeadlinePreset|Gas": "Gas",
  "DeadlinePreset|Internet": "Internet",
  "DeadlinePreset|Hausratversicherung": "Home contents insurance",
  "DeadlinePreset|Haftpflichtversicherung": "Liability insurance",
  "DeadlinePreset|Fitnessstudio": "Gym",
  "DeadlinePreset|Streaming-Abo": "Streaming subscription",
  "DeadlinePreset|Meist monatlich kündbar": "Usually cancellable every month",
  "DeadlinePreset|Zeitschrift": "Magazine",
  "DeadlineArea.other": "Other",
  "Checklist|Kliniktasche": "Hospital bag",
  "Checklist|Erstausstattung": "Baby essentials",
  "Checklist|Nach der Geburt": "After the birth",
  "Holiday|Neujahr": "New Year's Day",
  "Holiday|Heilige Drei Könige": "Epiphany",
  "Holiday|Karfreitag": "Good Friday",
  "Holiday|Ostermontag": "Easter Monday",
  "Holiday|Tag der Arbeit": "Labor Day",
  "Holiday|Christi Himmelfahrt": "Ascension Day",
  "Holiday|Pfingstmontag": "Whit Monday",
  "Holiday|Fronleichnam": "Corpus Christi",
  "Holiday|Tag der Deutschen Einheit": "German Unity Day",
  "Holiday|Allerheiligen": "All Saints' Day",
  "Holiday|1. Weihnachtstag": "Christmas Day",
  "Holiday|2. Weihnachtstag": "Boxing Day",
  "Holiday|Internationaler Frauentag": "International Women's Day",
  "Holiday|Ostersonntag": "Easter Sunday",
  "Holiday|Pfingstsonntag": "Whit Sunday",
  "Holiday|Reformationstag": "Reformation Day",
  "Holiday|Mariä Himmelfahrt": "Assumption Day",
  "Holiday|Buß- und Bettag": "Day of Repentance and Prayer",
  "Holiday|Weltkindertag": "World Children's Day",
  "ShoppingCategory.produce": "Fruit & vegetables",
  "ShoppingCategory.bakery": "Bread & bakery",
  "ShoppingCategory.dairy": "Chilled",
  "ShoppingCategory.meat": "Meat, cold cuts & fish",
  "ShoppingCategory.frozen": "Frozen",
  "ShoppingCategory.pantry": "Pasta, rice & cans",
  "ShoppingCategory.baking": "Baking & spices",
  "ShoppingCategory.drinks": "Drinks",
  "ShoppingCategory.snacks": "Sweets & snacks",
  "ShoppingCategory.household": "Drugstore & household",
  "ShoppingCategory.baby": "Baby & child",
  "ShoppingCategory.pet": "Pet supplies",
  "ShoppingCategory.other": "Other",
  "DeadlinePreset|HU/TÜV": "Car inspection",
  "DeadlinePreset|Monat steht auf der Plakette am hinteren Kennzeichen":
      "The month is on the sticker on the rear license plate",
  "DeadlinePreset|Inspektion": "Service",
  "DeadlinePreset|Winterreifen aufziehen": "Put on winter tires",
  "DeadlinePreset|Faustregel: von Oktober bis Ostern":
      "Rule of thumb: from October to Easter",
  "DeadlinePreset|Sommerreifen aufziehen": "Put on summer tires",
  "DeadlinePreset|Kfz-Versicherung prüfen": "Check car insurance",
  "DeadlinePreset|Verbandkasten tauschen": "Replace the first aid kit",
  "DeadlinePreset|Heizungswartung": "Heating maintenance",
  "DeadlinePreset|Rauchmelder testen": "Test smoke detectors",
  "DeadlinePreset|Schornsteinfeger": "Chimney sweep",
  "DeadlinePreset|Wasserfilter wechseln": "Change water filter",
  "DeadlinePreset|Feuerlöscher prüfen": "Check fire extinguisher",
  "DeadlinePreset|Zählerstände ablesen": "Read the meters",
  "DeadlinePreset|Impfung": "Vaccination",
  "DeadlinePreset|Entwurmung": "Deworming",
  "DeadlinePreset|Floh- und Zeckenschutz": "Flea and tick protection",
  "DeadlinePreset|Tierarzt-Check": "Vet checkup",
  "DeadlinePreset|Hundesteuer": "Dog tax",
  "ListTemplate|Urlaub": "Vacation",
  "ListTemplate|Kita-Tasche": "Daycare bag",
  "ListTemplate|Kliniktasche Geburt": "Hospital bag for the birth",
  "ListTemplate|Schwimmbad": "Swimming pool",
  "ListTemplate|Camping": "Camping",
  "CheckIn|Bin angekommen": "I've arrived",
  "CheckIn|Alles ok": "All okay",
  "CheckIn|Bin auf dem Heimweg": "On my way home",
  "CheckIn|Bitte abholen": "Please pick me up",
  "LocationAlert|{member} ist bei „{place}“ angekommen":
      "{member} arrived at “{place}”",
  "LocationAlert|{member} hat „{place}“ verlassen": "{member} left “{place}”",
  "LocationAlert|{member}: {note} (bei „{place}“)":
      "{member}: {note} (at “{place}”)",
  "Recurrence|täglich": "daily",
  "Recurrence|alle {every} Tage": "every {every} days",
  "Recurrence|wöchentlich": "weekly",
  "Recurrence|alle {every} Wochen": "every {every} weeks",
  "Recurrence|monatlich": "monthly",
  "Recurrence|alle {every} Monate": "every {every} months",
  "Recurrence|jährlich": "yearly",
  "Recurrence|alle {every} Jahre": "every {every} years",
  "Milestone|Hebt in Bauchlage kurz den Kopf":
      "Briefly lifts the head when lying on the tummy",
  "Milestone|Hält den Kopf sicher": "Holds the head steady",
  "Milestone|Dreht sich vom Rücken auf den Bauch": "Rolls from back to tummy",
  "Milestone|Sitzt frei ohne Stütze": "Sits without support",
  "Milestone|Krabbelt auf Händen und Knien": "Crawls on hands and knees",
  "Milestone|Manche Kinder lassen das Krabbeln ganz aus – das ist normal.":
      "Some children skip crawling entirely – that's normal.",
  "Milestone|Steht mit Festhalten": "Stands while holding on",
  "Milestone|Läuft an Möbeln entlang": "Cruises along furniture",
  "Milestone|Steht frei": "Stands alone",
  "Milestone|Erste freie Schritte": "First steps alone",
  "Milestone|Geht Treppen mit Festhalten": "Climbs stairs holding on",
  "Milestone|Rennt": "Runs",
  "Milestone|Springt mit beiden Beinen": "Jumps with both feet",
  "Milestone|Fährt Laufrad oder Dreirad": "Rides a balance bike or tricycle",
  "Milestone|Steht kurz auf einem Bein": "Stands briefly on one leg",
  "Milestone|Fährt Fahrrad ohne Stützräder":
      "Rides a bike without training wheels",
  "Milestone|Schwimmt (Seepferdchen)": "Swims (first swimming badge)",
  "Milestone|Das Seepferdchen ist ein erster Schritt; sicher schwimmen Kinder meist erst mit dem Bronze-Abzeichen.":
      "The first badge is a first step; most children only swim safely with the bronze badge.",
  "Milestone|Greift gezielt nach Dingen": "Reaches for things on purpose",
  "Milestone|Gibt Dinge von einer Hand in die andere":
      "Passes things from one hand to the other",
  "Milestone|Pinzettengriff mit Daumen und Zeigefinger":
      "Pincer grasp with thumb and index finger",
  "Milestone|Baut einen Turm aus Klötzen": "Builds a tower of blocks",
  "Milestone|Kritzelt mit Stift": "Scribbles with a pen",
  "Milestone|Malt einen Kreis": "Draws a circle",
  "Milestone|Schneidet mit der Kinderschere": "Cuts with child scissors",
  "Milestone|Malt einen Menschen mit Kopf, Armen und Beinen":
      "Draws a person with head, arms and legs",
  "Milestone|Gurrt und macht Vokal-Laute": "Coos and makes vowel sounds",
  "Milestone|Brabbelt Silbenketten („ba-ba-ba“)":
      "Babbles syllable chains (“ba-ba-ba”)",
  "Milestone|Erstes Wort mit Bedeutung": "First word with meaning",
  "Milestone|Zweiwortsätze („Mama Auto“)": "Two-word sentences (“Mommy car”)",
  "Milestone|Spricht in kurzen Sätzen": "Speaks in short sentences",
  "Milestone|Stellt „Warum?“-Fragen": "Asks “why?” questions",
  "Milestone|Erzählt kleine Geschichten": "Tells little stories",
  "Milestone|Liest erste Wörter": "Reads first words",
  "Milestone|Erstes soziales Lächeln": "First social smile",
  "Milestone|Lacht laut": "Laughs out loud",
  "Milestone|Fremdelt": "Stranger anxiety",
  "Milestone|Winkt „Tschüss“": "Waves “bye-bye”",
  "Milestone|Als-ob-Spiel (füttert die Puppe)": "Pretend play (feeds the doll)",
  "Milestone|Spielt gemeinsam mit anderen Kindern":
      "Plays together with other children",
  "Milestone|Hat eine beste Freundin / einen besten Freund":
      "Has a best friend",
  "Milestone|Trinkt aus dem Becher": "Drinks from a cup",
  "Milestone|Isst selbst mit dem Löffel": "Eats with a spoon by themselves",
  "Milestone|Tagsüber trocken": "Dry during the day",
  "Milestone|Nachts trocken": "Dry at night",
  "Milestone|Nachts trocken zu werden dauert oft deutlich länger als tagsüber.":
      "Becoming dry at night often takes much longer than during the day.",
  "Milestone|Zieht sich allein an": "Gets dressed alone",
  "Milestone|Bindet Schuhe selbst": "Ties shoes by themselves",
  "Milestone|Erster Zahn": "First tooth",
  "Milestone|Schläft (meist) durch": "Sleeps through the night (mostly)",
  "Milestone|Erster Wackelzahn": "First loose tooth",
  "Milestone|Stützt sich in Bauchlage auf die Unterarme":
      "Props up on the forearms on the tummy",
  "Milestone|Geht Treppen im Wechselschritt":
      "Climbs stairs with alternating feet",
  "Milestone|Fängt einen großen Ball": "Catches a large ball",
  "Milestone|Hüpft auf einem Bein": "Hops on one foot",
  "Milestone|Springt Seil": "Jumps rope",
  "Milestone|Öffnet die Fäustchen und betrachtet die Hände":
      "Opens the fists and looks at the hands",
  "Milestone|Bevorzugt eine Hand": "Prefers one hand",
  "Milestone|Ob rechts oder links, zeigt sich oft erst mit vier bis sechs Jahren sicher.":
      "Whether right or left often only becomes clear at four to six.",
  "Milestone|Schreibt den eigenen Namen": "Writes their own name",
  "Milestone|Schreibt Wörter und kurze Sätze":
      "Writes words and short sentences",
  "Milestone|Versteht „Nein“": "Understands “no”",
  "Milestone|Zeigt mit dem Finger auf Dinge": "Points at things with a finger",
  "Milestone|Zeigt auf Körperteile, wenn man fragt":
      "Points to body parts when asked",
  "Milestone|Spricht etwa 50 Wörter": "Says about 50 words",
  "Milestone|Spricht ein Kind mit zwei Jahren deutlich weniger, bei der U7 ansprechen.":
      "If a child says clearly fewer at two, mention it at the U7 check-up.",
  "Milestone|Ist auch für Fremde meist gut zu verstehen":
      "Is mostly understood by strangers too",
  "Milestone|Spricht alle Laute richtig": "Pronounces all sounds correctly",
  "Milestone|Lispeln ist bis etwa fünf Jahre oft noch normal.":
      "A lisp is often still normal until about five.",
  "Milestone|Liest flüssig und versteht das Gelesene":
      "Reads fluently and understands the text",
  "Milestone|Sucht Dinge, die vor seinen Augen versteckt wurden":
      "Looks for things hidden in front of them",
  "Milestone|Erkennt sich im Spiegel": "Recognises themselves in the mirror",
  "Milestone|Benennt Farben": "Names colours",
  "Milestone|Versteht, dass andere etwas anderes denken und wissen":
      "Understands that others think and know different things",
  "Milestone|Zählt bis zehn": "Counts to ten",
  "Milestone|Versteht gestern, heute und morgen":
      "Understands yesterday, today and tomorrow",
  "Milestone|Unterscheidet rechts und links": "Tells right from left",
  "Milestone|Liest die Uhrzeit auf einer Zeigeruhr":
      "Reads the time on an analogue clock",
  "Milestone|Denkt abstrakt und in Möglichkeiten („Was wäre, wenn …“)":
      "Thinks abstractly and in possibilities (“what if …”)",
  "Milestone|Spielt „Kuckuck“": "Plays peekaboo",
  "Milestone|Bemerkt, wenn andere traurig sind, und tröstet":
      "Notices when others are sad and comforts them",
  "Milestone|Hält sich an Spielregeln und wartet, bis es dran ist":
      "Follows game rules and waits for their turn",
  "Milestone|Wäscht und trocknet die Hände allein":
      "Washes and dries their hands alone",
  "Milestone|Putzt sich selbst die Zähne": "Brushes their own teeth",
  "Milestone|Nachputzen, bis das Kind flüssig schreiben kann – etwa bis acht Jahre.":
      "Brush again after them until they can write fluently – until about eight.",
  "Milestone|Geht allein zur Schule": "Walks to school alone",
  "Milestone|Tempo und Entfernung von Autos schätzen Kinder erst mit etwa acht bis zehn Jahren sicher ein.":
      "Children only judge the speed and distance of cars reliably at about eight to ten.",
  "Milestone|Fährt allein mit dem Rad im Straßenverkehr":
      "Cycles alone in traffic",
  "Milestone|In Deutschland fahren Kinder bis acht Jahre auf dem Gehweg; die Radfahrprüfung gibt es meist in der 4. Klasse.":
      "In Germany children ride on the pavement until eight; the cycling test usually comes in the fourth year of school.",
  "Milestone|Nabelschnurrest fällt ab": "Umbilical stump falls off",
  "Milestone|Hat das Geburtsgewicht wieder erreicht": "Back to birth weight",
  "Milestone|In den ersten Tagen nehmen Neugeborene bis zu etwa 10 % ab – das ist normal. Nach etwa zwei Wochen ist das Geburtsgewicht meist wieder erreicht.":
      "Newborns lose up to about 10 % of their weight in the first days – that is normal. After about two weeks most are back to their birth weight.",
  "Milestone|Kleine Fontanelle am Hinterkopf geschlossen":
      "Small fontanelle at the back of the head closed",
  "Milestone|Oft ist sie schon bei der Geburt fast zu.":
      "It is often almost closed at birth.",
  "Milestone|Geburtsgewicht verdoppelt": "Birth weight doubled",
  "Milestone|Augenfarbe steht fest": "Eye colour is settled",
  "Milestone|Bei manchen ändert sie sich bis ins dritte Lebensjahr.":
      "In some children it keeps changing into the third year.",
  "Milestone|Große Fontanelle geschlossen": "Large fontanelle closed",
  "Milestone|Die weiche Stelle oben am Kopf; die Kinderarztpraxis tastet sie bei den U-Untersuchungen ab.":
      "The soft spot on top of the head; the paediatrician feels it at the check-ups.",
  "Milestone|Geburtsgewicht verdreifacht": "Birth weight tripled",
  "Milestone|Alle 20 Milchzähne sind da": "All 20 baby teeth are through",
  "Milestone|Braucht keinen Mittagsschlaf mehr": "No longer needs a nap",
  "Milestone|Erster bleibender Backenzahn (Sechsjahrmolar)":
      "First permanent molar (six-year molar)",
  "Milestone|Er wächst hinter den Milchzähnen, ohne dass einer ausfällt – und wird leicht übersehen.":
      "It comes in behind the baby teeth without one falling out – and is easily missed.",
  "Milestone|Letzter Milchzahn fällt aus": "Last baby tooth falls out",
  "Milestone|Zweite bleibende Backenzähne (Zwölfjahrmolaren)":
      "Second permanent molars (twelve-year molars)",
  "Milestone|Endgröße erreicht": "Final height reached",
  "Milestone|Die Wachstumsfugen schließen sich; danach wächst man kaum noch.":
      "The growth plates close; after that there is hardly any growth.",
  "Milestone|Weisheitszähne": "Wisdom teeth",
  "Milestone|Bei manchen kommen sie nie oder bleiben im Kiefer.":
      "Some people never get them, or they stay in the jaw.",
  "Milestone|Schaut Gesichter aufmerksam an": "Looks closely at faces",
  "Milestone|Neugeborene sehen in 20–30 cm Abstand am schärfsten.":
      "Newborns see most sharply at 20–30 cm.",
  "Milestone|Folgt einem Gesicht mit den Augen": "Follows a face with the eyes",
  "Milestone|Dreht den Kopf zu Geräuschen": "Turns the head towards sounds",
  "Milestone|Reagiert auf den eigenen Namen": "Responds to their own name",
  "Milestone|Braucht das erste Deo": "Needs a first deodorant",
  "Milestone|Stärkerer Schweißgeruch kommt oft schon vor den sichtbaren Zeichen der Pubertät.":
      "Stronger body odour often comes before the visible signs of puberty.",
  "Milestone|Die Brust beginnt zu wachsen": "Breasts begin to develop",
  "Milestone|Die Hoden beginnen zu wachsen": "Testicles begin to grow",
  "Milestone|Meist das erste Zeichen der Pubertät bei Jungen. Beginnt es vor dem 9. Geburtstag oder bis zum 14. noch nicht, in der Kinderarztpraxis ansprechen.":
      "Usually the first sign of puberty in boys. If it starts before the 9th birthday or has not started by the 14th, mention it to the paediatrician.",
  "Milestone|Meist das erste sichtbare Zeichen der Pubertät. Beginnt sie vor dem 8. Geburtstag oder bis zum 13. noch nicht, in der Kinderarztpraxis ansprechen.":
      "Usually the first visible sign of puberty. If it starts before the 8th birthday or has not started by the 13th, mention it to the paediatrician.",
  "Milestone|Wachstumsschub der Pubertät": "Pubertal growth spurt",
  "Milestone|Im stärksten Jahr wachsen viele 8 bis 10 cm.":
      "In the fastest year many grow 8 to 10 cm.",
  "Milestone|Erste Periode": "First period",
  "Milestone|Meist etwa zwei Jahre nach Beginn der Brustentwicklung.":
      "Usually about two years after the breasts begin to develop.",
  "Milestone|Stimmbruch": "Voice breaks",
  "Milestone|Die Stimme kippt oft monatelang, bevor sie tiefer bleibt.":
      "The voice often cracks for months before it settles lower.",
  "Milestone|Erster Bartflaum": "First facial fuzz",
  "Phase|Reflexe des Neugeborenen": "Newborn reflexes",
  "Phase|Neugeborene greifen fest zu, wenn man ihre Handfläche berührt, suchen mit dem Mund nach der Brust und reißen bei Schreck die Arme auseinander (Moro-Reflex). Diese angeborenen Reflexe verschwinden in den ersten Monaten und machen bewussten Bewegungen Platz; die Kinderarztpraxis prüft sie bei den U-Untersuchungen.":
      "Newborns grip tightly when you touch their palm, root for the breast with their mouth and fling their arms out when startled (Moro reflex). These inborn reflexes fade over the first months and make way for deliberate movements; the paediatrician checks them at the check-ups.",
  "Phase|Viel Weinen in den ersten Wochen": "Lots of crying in the first weeks",
  "Phase|Viele Babys weinen in den ersten Wochen viel, oft am Abend. Am meisten meist um die sechste Woche, danach wird es weniger, bei den meisten bis zum dritten oder vierten Monat. Ein Baby niemals schütteln: Wenn die Nerven blank liegen, das Baby sicher ins Bettchen legen und kurz durchatmen. Hilfe gibt es in der Kinderarztpraxis und in Schreiambulanzen.":
      "Many babies cry a lot in the first weeks, often in the evening. It usually peaks around the sixth week and then eases off, for most by the third or fourth month. Never shake a baby: if your nerves are frayed, put the baby down safely in the cot and take a breather. The paediatrician and crying clinics can help.",
  "Phase|Zahnen": "Teething",
  "Phase|Bis zum dritten Geburtstag kommen 20 Milchzähne, meist zuerst die unteren Schneidezähne. Sabbern, Kauen und unruhige Nächte sind häufig. Hohes Fieber oder Durchfall kommen nicht vom Zahnen und gehören ärztlich angeschaut.":
      "By the third birthday 20 baby teeth come through, usually the lower front teeth first. Drooling, chewing and restless nights are common. High fever or diarrhoea are not caused by teething and should be seen by a doctor.",
  "Phase|Wortschatzspurt": "Vocabulary spurt",
  "Phase|Zwischen anderthalb und zweieinhalb Jahren lernen viele Kinder plötzlich jeden Tag neue Wörter und fangen an, sie zu kombinieren. Vorlesen, Bilderbücher anschauen und viel miteinander reden geben jetzt besonders viel Futter.":
      "Between one and a half and two and a half many children suddenly learn new words every day and start combining them. Reading aloud, looking at picture books and lots of talking give them plenty to work with now.",
  "Phase|Junge Erwachsene": "Young adults",
  "Phase|Mit 18 ist das Kind volljährig, die Entwicklung geht aber weiter: Ausbildung oder Studium, vielleicht der Auszug, eigene Beziehungen. Eltern werden vom Bestimmer zum Ratgeber – wenn sie gefragt werden.":
      "At 18 the child is legally an adult, but development goes on: training or university, perhaps moving out, their own relationships. Parents go from deciding to advising – when asked.",
  "Phase|Sehen: Gesichter auf Armlänge": "Seeing: faces at arm's length",
  "Phase|Neugeborene sehen in etwa 20 bis 30 Zentimetern Abstand am schärfsten – so weit wie bis zum Gesicht, wenn man sie im Arm hält. Alles weiter Entfernte bleibt verschwommen. Am liebsten schauen sie in Gesichter und auf starke Hell-Dunkel-Kontraste.":
      "Newborns see most sharply at about 20 to 30 centimetres – as far as the face of whoever holds them in their arms. Anything further away stays blurred. They love looking at faces and at strong light–dark contrasts.",
  "Phase|Hören: von Anfang an": "Hearing: from the very start",
  "Phase|Hören kann das Baby schon im Bauch, die Stimme der Mutter erkennt es gleich nach der Geburt wieder. Laute Geräusche erschrecken es, ruhige Stimmen beruhigen. Ab etwa drei bis vier Monaten dreht es den Kopf zu Geräuschen. Ob das Gehör gesund ist, prüft das Hörscreening in den ersten Lebenstagen.":
      "Babies can already hear in the womb and recognise their mother's voice right after birth. Loud noises startle them, calm voices soothe them. From about three to four months they turn their head towards sounds. The hearing screening in the first days of life checks that their hearing is healthy.",
  "Phase|Sehen: Farben, Bewegung, Tiefe": "Seeing: colours, movement, depth",
  "Phase|Das Baby folgt Gesichtern und Spielzeug mit den Augen, beide Augen arbeiten immer besser zusammen. Farben unterscheidet es nach und nach, kräftige wie Rot zuerst. Mit etwa drei bis fünf Monaten beginnt das räumliche Sehen: Jetzt greift es gezielt nach Dingen.":
      "The baby follows faces and toys with the eyes, and both eyes work together better and better. Colours come gradually, strong ones like red first. At around three to five months depth vision begins: now the baby reaches for things on purpose.",
  "Phase|Sehen: auch in die Ferne": "Seeing: into the distance too",
  "Phase|Vertraute Menschen erkennt das Baby jetzt auch quer durch den Raum, und es verfolgt schnelle Bewegungen. So scharf wie Erwachsene sieht ein Kind aber erst im Vorschulalter; ob beide Augen gut sehen, wird bei den U-Untersuchungen geprüft.":
      "The baby now recognises familiar people across the room and follows fast movements. Children only see as sharply as adults by preschool age; the regular check-ups test whether both eyes see well.",
  "Phase|Autonomiephase („Trotzphase“)": "Autonomy phase (“terrible twos”)",
  "Phase|Das Kind entdeckt seinen eigenen Willen, kann starke Gefühle aber noch kaum steuern – Wutanfälle gehören dazu und sind kein Erziehungsfehler. Ruhe, klare und liebevolle Grenzen und kleine Wahlmöglichkeiten („die rote oder die blaue Jacke?“) helfen. Meist klingt die Phase bis etwa vier Jahre ab.":
      "The child discovers their own will but can hardly control strong feelings yet – tantrums are part of it and not a parenting failure. Calm, clear and loving limits and small choices (“the red or the blue jacket?”) help. The phase usually fades by about four.",
  "Phase|Magisches Denken": "Magical thinking",
  "Phase|Fantasie und Wirklichkeit verschwimmen: Kuscheltiere haben Gefühle, unter dem Bett kann ein Monster wohnen, und vielleicht hat der eigene Wunsch den Regen gemacht. Ängste aus dieser Welt sind echt; sie brauchen Trost, nicht den Satz „Das gibt es doch gar nicht“. Mitspielen ist erlaubt.":
      "Fantasy and reality blur: cuddly toys have feelings, a monster might live under the bed, and perhaps their own wish made it rain. Fears from this world are real; they need comfort, not “that doesn't exist”. Playing along is allowed.",
  "Phase|„Wackelzahnpubertät“": "“Loose-tooth puberty”",
  "Phase|Zwischen fünf und sieben Jahren werden viele Kinder wieder launischer, widersprechen mehr und sind schnell gekränkt. Sie wollen groß sein und brauchen doch viel Nähe; der Wechsel in die Schule kostet zusätzlich Kraft. Mit der echten Pubertät hat das nichts zu tun – die Phase geht vorbei.":
      "Between five and seven many children become moodier again, argue more and are quickly hurt. They want to be big and still need a lot of closeness; starting school takes extra energy. It has nothing to do with real puberty – the phase passes.",
  "Phase|Vorpubertät": "Pre-puberty",
  "Phase|Der Körper stellt sich hormonell um, bevor man viel davon sieht: stärkerer Schweißgeruch, fettigere Haut und Haare, Stimmungsschwankungen. Freundinnen und Freunde werden wichtiger, Eltern manchmal peinlich. Ein guter Zeitpunkt, offen über die kommenden Veränderungen zu sprechen.":
      "Hormones start changing before much is visible: stronger body odour, oilier skin and hair, mood swings. Friends become more important, parents sometimes embarrassing. A good time to talk openly about the changes ahead.",
  "Phase|Pubertät: Beginn": "Puberty: the start",
  "Phase|Der Körper verändert sich sichtbar, und das Kind wächst schnell. Bei Mädchen beginnt die Pubertät meist zwischen 8 und 13, bei Jungen zwischen 9 und 14 Jahren. Viele fühlen sich jetzt unsicher im eigenen Körper und vergleichen sich ständig. Es hilft, über Periode, Stimmbruch und Gefühle zu sprechen, bevor sie da sind.":
      "The body changes visibly and the child grows fast. In girls puberty usually starts between 8 and 13, in boys between 9 and 14. Many now feel unsure about their body and compare themselves all the time. It helps to talk about periods, the voice breaking and feelings before they arrive.",
  "Phase|Pubertät: Mitte": "Puberty: the middle",
  "Phase|Die Suche nach dem eigenen Ich steht im Vordergrund: Abgrenzung von den Eltern, Streit um Regeln, erste Liebe, Ausprobieren. Das Gehirn baut um; Gefühle sind stark, die Selbstkontrolle reift erst später. Verlässlichkeit, Interesse und Vertrauen helfen mehr als Kontrolle.":
      "Finding their own self comes first: pulling away from parents, arguments about rules, first love, trying things out. The brain is rebuilding; feelings are strong, self-control matures only later. Reliability, interest and trust help more than control.",
  "Phase|Spätpubertät": "Late adolescence",
  "Phase|Der Körper ist weitgehend erwachsen, das Denken planvoller, und das Verhältnis zu den Eltern wird ebenbürtiger. Ganz fertig ist das Gehirn noch nicht: Vor allem Planung und Selbststeuerung reifen bis Mitte zwanzig.":
      "The body is largely grown up, thinking becomes more deliberate, and the relationship with parents more equal. The brain isn't quite finished: planning and self-control in particular keep maturing into the mid-twenties.",
  "Checkup|U1 – Neugeborenen-Erstuntersuchung":
      "U1 – first newborn examination",
  "Checkup|direkt nach der Geburt": "right after the birth",
  "Checkup|U2 – Neugeborenen-Basisuntersuchung":
      "U2 – basic newborn examination",
  "Checkup|3.–10. Lebenstag": "day 3–10 of life",
  "Checkup|U3": "U3",
  "Checkup|4.–5. Lebenswoche": "week 4–5 of life",
  "Checkup|U4": "U4",
  "Checkup|3.–4. Lebensmonat": "month 3–4 of life",
  "Checkup|U5": "U5",
  "Checkup|6.–7. Lebensmonat": "month 6–7 of life",
  "Checkup|U6": "U6",
  "Checkup|10.–12. Lebensmonat": "month 10–12 of life",
  "Checkup|U7": "U7",
  "Checkup|21.–24. Lebensmonat": "month 21–24 of life",
  "Checkup|U7a": "U7a",
  "Checkup|34.–36. Lebensmonat": "month 34–36 of life",
  "Checkup|U8": "U8",
  "Checkup|46.–48. Lebensmonat": "month 46–48 of life",
  "Checkup|U9 – vor der Einschulung": "U9 – before starting school",
  "Checkup|60.–64. Lebensmonat": "month 60–64 of life",
  "Checkup|U10": "U10",
  "Checkup|7–8 Jahre": "7–8 years",
  "Checkup|U11": "U11",
  "Checkup|9–10 Jahre": "9–10 years",
  "Checkup|J1 – Jugenduntersuchung": "J1 – adolescent checkup",
  "Checkup|12–14 Jahre": "12–14 years",
  "Checkup|J2": "J2",
  "Checkup|16–17 Jahre": "16–17 years",
  "Vaccination|RSV (Antikörper-Prophylaxe)": "RSV (antibody prophylaxis)",
  "Vaccination|einmalig": "once",
  "Vaccination|Geboren Oktober–März: bald nach der Geburt (U2). Geboren April–September: im Herbst vor der ersten RSV-Saison. Geboren Januar–März und noch ohne: im Herbst nachholen, bis zum 1. Geburtstag.":
      "Born October–March: soon after birth (U2). Born April–September: in the autumn before the first RSV season. Born January–March and not yet given: catch up in the autumn, until the first birthday.",
  "Vaccination|Rotaviren": "Rotavirus",
  "Vaccination|1. Dosis": "1st dose",
  "Vaccination|Schluckimpfung ab 6 Wochen, Beginn spätestens mit 12 Wochen.":
      "Oral vaccine from 6 weeks, to be started by 12 weeks at the latest.",
  "Vaccination|2. Dosis": "2nd dose",
  "Vaccination|3. Dosis": "3rd dose",
  "Vaccination|Je nach Impfstoff nötig; die Serie endet spätestens mit 24 bzw. 32 Wochen.":
      "Needed depending on the vaccine; the series ends by 24 or 32 weeks at the latest.",
  "Vaccination|Sechsfach (Tetanus, Diphtherie, Keuchhusten, Hib, Polio, Hepatitis B)":
      "Six-in-one (tetanus, diphtheria, whooping cough, Hib, polio, hepatitis B)",
  "Vaccination|Pneumokokken": "Pneumococcus",
  "Vaccination|Meningokokken B": "Meningococcus B",
  "Vaccination|Masern, Mumps, Röteln, Windpocken":
      "Measles, mumps, rubella, chickenpox",
  "Vaccination|Meningokokken C": "Meningococcus C",
  "Vaccination|Für Kita und Schule ist der Masernschutz Pflicht.":
      "Measles protection is mandatory for daycare and school (Germany).",
  "Vaccination|Tetanus, Diphtherie, Keuchhusten":
      "Tetanus, diphtheria, whooping cough",
  "Vaccination|Auffrischung": "Booster",
  "Vaccination|Mit 5–6 Jahren.": "At 5–6 years.",
  "Vaccination|HPV (Humane Papillomviren)": "HPV (human papillomavirus)",
  "Vaccination|Mit 9–14 Jahren, für alle Kinder, nachholen bis zum 18. Geburtstag.":
      "At 9–14 years, for all children; catch up until the 18th birthday.",
  "Vaccination|Mit 12–14 Jahren, nachholen bis zum 25. Geburtstag.":
      "At 12–14 years; catch up until the 25th birthday.",
  "Vaccination|Mindestens 5 Monate nach der 1. Dosis.":
      "At least 5 months after the 1st dose.",
  "Vaccination|Tetanus, Diphtherie, Keuchhusten, Polio":
      "Tetanus, diphtheria, whooping cough, polio",
  "Vaccination|Mit 9–16 Jahren.": "At 9–16 years.",
  "PregnancyWeek|ein Mohnsamen": "a poppy seed",
  "PregnancyWeek|Die Einnistung ist geschafft.": "Implantation is done.",
  "PregnancyWeek|ein Sesamkorn": "a sesame seed",
  "PregnancyWeek|Das Herz beginnt sich zu bilden.": "The heart begins to form.",
  "PregnancyWeek|eine Linse": "a lentil",
  "PregnancyWeek|Im Ultraschall ist oft schon der Herzschlag zu sehen.":
      "The heartbeat can often already be seen on the ultrasound.",
  "PregnancyWeek|eine Blaubeere": "a blueberry",
  "PregnancyWeek|Ärmchen und Beinchen knospen.":
      "Little arms and legs are budding.",
  "PregnancyWeek|eine Himbeere": "a raspberry",
  "PregnancyWeek|Finger und Zehen entstehen.": "Fingers and toes are forming.",
  "PregnancyWeek|eine Kirsche": "a cherry",
  "PregnancyWeek|Alle Organe sind angelegt.": "All organs are in place.",
  "PregnancyWeek|eine Erdbeere": "a strawberry",
  "PregnancyWeek|Aus dem Embryo wird ein Fötus.": "The embryo becomes a fetus.",
  "PregnancyWeek|eine Feige": "a fig",
  "PregnancyWeek|Das Baby bewegt sich schon – spüren kann man es noch nicht.":
      "The baby is already moving – it can't be felt yet.",
  "PregnancyWeek|eine Limette": "a lime",
  "PregnancyWeek|Das erste Drittel ist bald geschafft.":
      "The first trimester is almost done.",
  "PregnancyWeek|eine Zitrone": "a lemon",
  "PregnancyWeek|Das zweite Trimester beginnt.": "The second trimester begins.",
  "PregnancyWeek|ein Pfirsich": "a peach",
  "PregnancyWeek|Das Baby kann schon Grimassen schneiden.":
      "The baby can already make faces.",
  "PregnancyWeek|ein Apfel": "an apple",
  "PregnancyWeek|Die Haut ist noch ganz dünn.": "The skin is still very thin.",
  "PregnancyWeek|eine Avocado": "an avocado",
  "PregnancyWeek|Manche spüren jetzt erste Bewegungen.":
      "Some feel the first movements now.",
  "PregnancyWeek|eine Birne": "a pear",
  "PregnancyWeek|Fettpolster beginnen sich zu bilden.":
      "Fat pads begin to form.",
  "PregnancyWeek|eine Paprika": "a bell pepper",
  "PregnancyWeek|Das Baby hört erste Geräusche.":
      "The baby hears its first sounds.",
  "PregnancyWeek|eine Mango": "a mango",
  "PregnancyWeek|Bergfest naht!": "Halfway there soon!",
  "PregnancyWeek|eine Banane": "a banana",
  "PregnancyWeek|Halbzeit – ab jetzt wird von Kopf bis Fuß gemessen.":
      "Halfway – from now on it is measured from head to toe.",
  "PregnancyWeek|eine Karotte": "a carrot",
  "PregnancyWeek|Tritte werden kräftiger.": "Kicks get stronger.",
  "PregnancyWeek|eine Papaya": "a papaya",
  "PregnancyWeek|Das Baby erkennt Stimmen.": "The baby recognizes voices.",
  "PregnancyWeek|eine Grapefruit": "a grapefruit",
  "PregnancyWeek|Die Lunge reift.": "The lungs are maturing.",
  "PregnancyWeek|ein Maiskolben": "an ear of corn",
  "PregnancyWeek|Ab jetzt hat ein Frühchen gute Chancen.":
      "From now on a preemie has a good chance.",
  "PregnancyWeek|ein Blumenkohl": "a cauliflower",
  "PregnancyWeek|Das Baby hat einen Schlaf-Wach-Rhythmus.":
      "The baby has a sleep-wake rhythm.",
  "PregnancyWeek|ein Salatkopf": "a head of lettuce",
  "PregnancyWeek|Die Augen öffnen sich.": "The eyes open.",
  "PregnancyWeek|ein Brokkoli": "a broccoli",
  "PregnancyWeek|Das zweite Trimester endet.": "The second trimester ends.",
  "PregnancyWeek|eine Aubergine": "an eggplant",
  "PregnancyWeek|Das letzte Drittel beginnt.": "The last trimester begins.",
  "PregnancyWeek|ein Butternusskürbis": "a butternut squash",
  "PregnancyWeek|Muskeln und Lunge reifen weiter.":
      "Muscles and lungs keep maturing.",
  "PregnancyWeek|ein Kohlkopf": "a cabbage",
  "PregnancyWeek|Das Gehirn wächst schnell.": "The brain is growing fast.",
  "PregnancyWeek|eine Kokosnuss": "a coconut",
  "PregnancyWeek|Es wird eng im Bauch.": "It is getting tight in the belly.",
  "PregnancyWeek|ein Hokkaido-Kürbis": "a red kuri squash",
  "PregnancyWeek|Die meisten Babys drehen sich jetzt mit dem Kopf nach unten.":
      "Most babies turn head down now.",
  "PregnancyWeek|eine Ananas": "a pineapple",
  "PregnancyWeek|Die Knochen härten aus – bis auf den Schädel.":
      "The bones harden – except for the skull.",
  "PregnancyWeek|eine Honigmelone": "a honeydew melon",
  "PregnancyWeek|Zeit, die Kliniktasche zu packen.":
      "Time to pack the hospital bag.",
  "PregnancyWeek|eine Galiamelone": "a galia melon",
  "PregnancyWeek|Das Baby legt vor allem an Gewicht zu.":
      "The baby mainly gains weight.",
  "PregnancyWeek|ein Römersalat": "a romaine lettuce",
  "PregnancyWeek|Ab jetzt heißt es: bereit sein.": "From now on: be ready.",
  "PregnancyWeek|ein Mangold": "a bunch of chard",
  "PregnancyWeek|Ab 37+0 gilt das Baby als reif geboren.":
      "From 37+0 the baby counts as full-term.",
  "PregnancyWeek|eine Lauchstange": "a leek",
  "PregnancyWeek|Jeden Tag kann es losgehen.": "It can start any day.",
  "PregnancyWeek|eine kleine Wassermelone": "a small watermelon",
  "PregnancyWeek|Die Käseschmiere wird weniger.": "The vernix is getting less.",
  "PregnancyWeek|ein Kürbis": "a pumpkin",
  "PregnancyWeek|Der errechnete Termin ist da – nur wenige Babys kommen genau heute.":
      "The due date is here – only a few babies come exactly today.",
  "PregnancyTask|Hebamme suchen": "Find a midwife",
  "PregnancyTask|Hebammen sind oft früh ausgebucht – für Vorsorge und Wochenbett am besten gleich nach dem positiven Test anfragen.":
      "Midwives are often booked up early – best ask right after the positive test, for prenatal care and the time after the birth.",
  "PregnancyTask|1. Ultraschall-Screening": "1st ultrasound screening",
  "PregnancyTask|Mutterpass: 8+0 bis 11+6.": "Maternity record: 8+0 to 11+6.",
  "PregnancyTask|Geburtsvorbereitungskurs anmelden":
      "Sign up for a birth preparation class",
  "PregnancyTask|Der Kurs selbst liegt meist zwischen SSW 25 und 35.":
      "The class itself is usually between week 25 and 35.",
  "PregnancyTask|2. Ultraschall-Screening": "2nd ultrasound screening",
  "PregnancyTask|Mutterpass: 18+0 bis 21+6.": "Maternity record: 18+0 to 21+6.",
  "PregnancyTask|Zuckertest (Glukose)": "Glucose test",
  "PregnancyTask|Test auf Schwangerschaftsdiabetes: 24+0 bis 27+6.":
      "Test for gestational diabetes: 24+0 to 27+6.",
  "PregnancyTask|Keuchhusten-Impfung": "Whooping cough vaccination",
  "PregnancyTask|STIKO: zu Beginn des letzten Drittels – schützt das Baby in den ersten Monaten.":
      "STIKO: at the start of the last trimester – protects the baby in the first months.",
  "PregnancyTask|3. Ultraschall-Screening": "3rd ultrasound screening",
  "PregnancyTask|Mutterpass: 28+0 bis 31+6.": "Maternity record: 28+0 to 31+6.",
  "PregnancyTask|In der Geburtsklinik anmelden":
      "Register at the maternity clinic",
  "PregnancyTask|Oft mit Vorgespräch und Kreißsaalführung.":
      "Often with a preliminary talk and a delivery room tour.",
  "PregnancyTask|Kinderarzt suchen": "Find a pediatrician",
  "PregnancyTask|Für die U2 und die weiteren Vorsorgen.":
      "For the U2 and the following checkups.",
  "PregnancyTask|Kliniktasche packen": "Pack the hospital bag",
  "PregnancyTask|Siehe Checkliste.": "See the checklist.",
  "PregnancyTask|Mutterschaftsgeld beantragen": "Apply for maternity benefit",
  "PregnancyTask|Bei der Krankenkasse, mit Bescheinigung über den Termin (frühestens 7 Wochen vor ET). Mutterschutz beginnt 6 Wochen vor ET.":
      "At the health insurance, with a certificate of the due date (at the earliest 7 weeks before it). Maternity leave starts 6 weeks before the due date (Germany).",
  "ChecklistItem|Mutterpass, Versichertenkarte, Personalausweis":
      "Maternity record, insurance card, ID card",
  "ChecklistItem|Familienstammbuch bzw. Geburts-/Heiratsurkunde":
      "Family register or birth/marriage certificate",
  "ChecklistItem|Bequeme Kleidung, Bademantel, Hausschuhe":
      "Comfortable clothes, bathrobe, slippers",
  "ChecklistItem|Still-BH, Stilleinlagen, Wochenbett-Unterhosen":
      "Nursing bra, nursing pads, postpartum underwear",
  "ChecklistItem|Kulturbeutel, Haargummi, Lippenpflege":
      "Toiletry bag, hair tie, lip balm",
  "ChecklistItem|Snacks und Getränke für die Geburt":
      "Snacks and drinks for the birth",
  "ChecklistItem|Handy-Ladekabel": "Phone charger",
  "ChecklistItem|Babykleidung für die Heimfahrt (Body, Strampler, Mütze, Jäckchen)":
      "Baby clothes for the trip home (bodysuit, romper, hat, little jacket)",
  "ChecklistItem|Babyschale fürs Auto (einbauen üben!)":
      "Infant car seat (practice installing it!)",
  "ChecklistItem|Beistellbett oder Babybett mit fester Matratze":
      "Bedside crib or crib with a firm mattress",
  "ChecklistItem|Schlafsäcke (keine Decke, kein Kissen)":
      "Sleeping bags (no blanket, no pillow)",
  "ChecklistItem|Kinderwagen oder Trage": "Stroller or carrier",
  "ChecklistItem|Bodys und Strampler (Gr. 50/56 und 62)":
      "Bodysuits and rompers (sizes 50/56 and 62)",
  "ChecklistItem|Windeln, Feuchttücher oder Waschlappen":
      "Diapers, wet wipes or washcloths",
  "ChecklistItem|Wickelunterlage, Wundschutzcreme":
      "Changing pad, diaper cream",
  "ChecklistItem|Badethermometer, Kapuzenhandtuch":
      "Bath thermometer, hooded towel",
  "ChecklistItem|Fieberthermometer": "Fever thermometer",
  "ChecklistItem|Geburt beim Standesamt anzeigen (innerhalb einer Woche; oft über die Klinik)":
      "Register the birth at the registry office (within a week; often via the clinic)",
  "ChecklistItem|Baby bei der Krankenkasse anmelden":
      "Register the baby with the health insurance",
  "ChecklistItem|Kindergeld bei der Familienkasse beantragen":
      "Apply for child benefit at the family benefits office",
  "ChecklistItem|Elterngeld beantragen (rückwirkend nur 3 Monate)":
      "Apply for parental allowance (only 3 months retroactively)",
  "ChecklistItem|Arbeitgeber informieren, Elternzeit anmelden (7 Wochen vorher)":
      "Inform the employer, register parental leave (7 weeks before)",
  "ChecklistItem|Termin für die U2 (3.–10. Lebenstag)":
      "Appointment for the U2 (day 3–10 of life)",
  "ChecklistItem|Wochenbett-Hebamme bestätigen":
      "Confirm the postpartum midwife",
  "TemplateItem|Ausweise & Reisepässe": "IDs & passports",
  "TemplateItem|Krankenversichertenkarten": "Health insurance cards",
  "TemplateItem|Buchungsbestätigungen": "Booking confirmations",
  "TemplateItem|Unterwäsche & Socken": "Underwear & socks",
  "TemplateItem|Schlafanzüge": "Pajamas",
  "TemplateItem|Regenjacken": "Rain jackets",
  "TemplateItem|Badesachen": "Swimwear",
  "TemplateItem|Zahnbürsten & Zahnpasta": "Toothbrushes & toothpaste",
  "TemplateItem|Sonnencreme": "Sunscreen",
  "TemplateItem|Reiseapotheke": "Travel first aid kit",
  "TemplateItem|Ladegeräte": "Chargers",
  "TemplateItem|Kuscheltier": "Cuddly toy",
  "TemplateItem|Spiele & Bücher für die Fahrt": "Games & books for the trip",
  "TemplateItem|Snacks & Getränke": "Snacks & drinks",
  "TemplateItem|Wechselkleidung": "Change of clothes",
  "TemplateItem|Windeln & Feuchttücher": "Diapers & wet wipes",
  "TemplateItem|Matschhose & Gummistiefel": "Rain pants & rubber boots",
  "TemplateItem|Hausschuhe": "Slippers",
  "TemplateItem|Trinkflasche": "Water bottle",
  "TemplateItem|Brotdose": "Lunch box",
  "TemplateItem|Sonnenhut / Mütze": "Sun hat / cap",
  "TemplateItem|Mutterpass": "Maternity record",
  "TemplateItem|Versichertenkarte & Ausweis": "Insurance card & ID",
  "TemplateItem|Familienstammbuch / Geburtsurkunden":
      "Family register / birth certificates",
  "TemplateItem|Bequeme Kleidung & Bademantel":
      "Comfortable clothes & bathrobe",
  "TemplateItem|Still-BHs & Stilleinlagen": "Nursing bras & nursing pads",
  "TemplateItem|Hausschuhe & warme Socken": "Slippers & warm socks",
  "TemplateItem|Kulturbeutel": "Toiletry bag",
  "TemplateItem|Ladekabel": "Charging cable",
  "TemplateItem|Erstausstattung Baby": "Baby essentials",
  "TemplateItem|Mützchen & Söckchen": "Little hat & socks",
  "TemplateItem|Babyschale fürs Auto": "Infant car seat",
  "TemplateItem|Handtücher": "Towels",
  "TemplateItem|Schwimmflügel": "Water wings",
  "TemplateItem|Duschgel & Shampoo": "Shower gel & shampoo",
  "TemplateItem|Haarbürste": "Hairbrush",
  "TemplateItem|Münzen für den Spind": "Coins for the locker",
  "TemplateItem|Snacks": "Snacks",
  "TemplateItem|Zelt & Heringe": "Tent & pegs",
  "TemplateItem|Schlafsäcke & Isomatten": "Sleeping bags & sleeping mats",
  "TemplateItem|Stirnlampen": "Headlamps",
  "TemplateItem|Campingkocher & Gas": "Camping stove & gas",
  "TemplateItem|Geschirr & Besteck": "Dishes & cutlery",
  "TemplateItem|Mückenschutz": "Insect repellent",
  "TemplateItem|Erste-Hilfe-Set": "First aid kit",
  "Client|Anmeldung bei Google abgebrochen": "Google sign-in canceled",
  "Client|Google-Anmeldung fehlgeschlagen ({error})":
      "Google sign-in failed ({error})",
  "Client|Die Google-Anmeldung wurde nicht abgeschlossen":
      "The Google sign-in was not completed",
  "Client|Mit Google verbunden": "Connected with Google",
  "Client|Nicht verbunden": "Not connected",
  "Client|Du kannst dieses Fenster schließen und zu Famio zurückkehren.":
      "You can close this window and return to Famio.",
  "Client|Google-Kalender bitte in der Famio-App am Computer oder Handy verbinden.":
      "Please connect Google Calendar in the Famio app on the computer or phone.",
  "Client|Das Zertifikat des Servers passt nicht zum bestätigten. Wurde der Server neu eingerichtet? Dann die Adresse neu eingeben und den Fingerabdruck mit dem Server-Log vergleichen.":
      "The server's certificate does not match the confirmed one. Was the server set up again? Then enter the address again and compare the fingerprint with the server log.",
  "Client|Verschlüsselte Verbindung fehlgeschlagen":
      "Encrypted connection failed",
  "Client|Das ist kein Famio-Server": "This is not a Famio server",
  "Client|Der Abgleich ist unerwartet abgebrochen. Famio versucht es wieder.":
      "Syncing stopped unexpectedly. Famio will try again.",
  "Client|Der Speicher auf diesem Gerät ist voll. Mach etwas Platz frei und versuche es dann noch einmal.":
      "The storage on this device is full. Free up some space, then try again.",
  "Client|Upload fehlgeschlagen ({error})": "Upload failed ({error})",
  "Client|Server nicht erreichbar ({error})": "Server not reachable ({error})",
  "Client|Die Adresse wurde nicht gefunden. Ist sie richtig geschrieben?":
      "The address was not found. Is it spelled correctly?",
  "Client|Unter dieser Adresse antwortet kein Famio-Server.":
      "No Famio server answers at this address.",
  "Client|Der Server antwortet nicht. Ist das Gerät im richtigen Netz?":
      "The server does not answer. Is the device on the right network?",
  "Client|Keine Netzverbindung zum Server.":
      "No network connection to the server.",
  "Client|Server nicht erreichbar: {cause}": "Server not reachable: {cause}",
  "Client|Unerwartete Antwort vom Server (HTTP {status})":
      "Unexpected answer from the server (HTTP {status})",
  "Client|Fehler {status}": "Error {status}",
  "Client|🚗 Bringen: {title}": "🚗 Drop off: {title}",
  "Client|🚗 Abholen: {title}": "🚗 Pick up: {title}",
  "Server|Zu viele Fehlversuche. Bitte in {minutes} Minute(n) erneut versuchen.":
      "Too many failed attempts. Please try again in {minutes} minute(s).",
  "Server|Nicht angemeldet": "Not signed in",
  "Server|Nicht verfügbar": "Not available",
  "Server|Im Release fehlt SHA256SUMS.txt.":
      "The release has no SHA256SUMS.txt.",
  "Server|Das Release ist nicht signiert.": "The release is not signed.",
  "Server|Die Signatur des Releases passt nicht.":
      "The release's signature does not match.",
  "Server|Für Version {version} gibt es kein Release.":
      "There is no release for version {version}.",
  "Server|Release-Liste antwortet mit {code}.":
      "The release list answers with {code}.",
  "Server|Download antwortet mit {code}.": "The download answers with {code}.",
  "Server|Das Paket ist zu groß.": "The package is too large.",
  "Server|Die Prüfsumme von {file} passt nicht.":
      "The checksum of {file} does not match.",
  "Server|Kein App-Update verfügbar": "No app update available",
  "Server|Bitte das Token eines Paperless-ngx-Benutzers eintragen.":
      "Please enter the token of a Paperless-ngx user.",
  "Server|Die Adresse von Paperless-ngx beginnt mit http:// oder https://.":
      "The Paperless-ngx address starts with http:// or https://.",
  "Server|Keine Verbindung zu Paperless-ngx ({error}).":
      "No connection to Paperless-ngx ({error}).",
  "Server|Das PhotoVault-Konto muss erst in PhotoVault die Zwei-Faktor-Anmeldung einrichten.":
      "The PhotoVault account must first set up two-factor sign-in in PhotoVault.",
  "Server|Unter dieser Adresse antwortet kein PhotoVault.":
      "No PhotoVault answers at this address.",
  "Server|Erst mit PhotoVault verbinden.": "Connect to PhotoVault first.",
  "Server|Dieses Album gibt es in PhotoVault nicht.":
      "This album does not exist in PhotoVault.",
  "Server|Keine Verbindung zu PhotoVault ({error}).":
      "No connection to PhotoVault ({error}).",
  "Server|Mitglied „{name}“": "Member “{name}”",
  "Server|Kind „{name}“": "Child “{name}”",
  "Server|Kontakt „{name}“": "Contact “{name}”",
  "Server|Kalender: „{title}“": "Calendar: “{title}”",
  "Server|Kalender „{calendar}“: „{title}“": "Calendar “{calendar}”: “{title}”",
  "Server|PhotoVault nimmt das Foto nicht an ({status} {body}).":
      "PhotoVault does not accept the photo ({status} {body}).",
  "Server|Das ist kein PhotoVault-Link zum Teilen (…/teilen/…).":
      "This is not a PhotoVault share link (…/teilen/…).",
  "Server|Der Link ist mit einem Passwort geschützt: bitte eintragen.":
      "The link is protected by a password: please enter it.",
  "Server|PhotoVault kennt diesen Link nicht (mehr).":
      "PhotoVault does not know this link (any more).",
  "Server|Dieser Link nimmt keine Beiträge an: in PhotoVault beim Teilen „Beiträge erlauben“ einschalten.":
      "This link does not take contributions: switch on “Allow contributions” when sharing in PhotoVault.",
  "Server|PhotoVault lehnt das Passwort des Links ab.":
      "PhotoVault rejects the link’s password.",
  "Server|PhotoVault antwortet mit Fehler {status}.":
      "PhotoVault answers with error {status}.",
  "Server|Die Adresse von PhotoVault beginnt mit http:// oder https://.":
      "PhotoVault’s address starts with http:// or https://.",
  "Server|PhotoVault lehnt die Anmeldung ab.":
      "PhotoVault rejects the sign-in.",
  "Server|PhotoVault: zu viele Versuche, bitte später noch einmal.":
      "PhotoVault: too many attempts, please try again later.",
  "Server|Paperless-ngx lehnt das Token ab.":
      "Paperless-ngx rejects the token.",
  "Server|Paperless-ngx antwortet mit Fehler {status}.":
      "Paperless-ngx answers with error {status}.",
  "Server|Unter dieser Adresse antwortet kein Paperless-ngx.":
      "No Paperless-ngx answers at this address.",
  "Server|Der Port liegt zwischen 1 und 65535.":
      "The port is between 1 and 65535.",
  "Server|Bitte den Benutzernamen des Postfachs eintragen.":
      "Please enter the user name of the mailbox.",
  "Server|Bitte das Passwort des Postfachs eintragen.":
      "Please enter the password of the mailbox.",
  "Server|Das Passwort ist zu lang.": "The password is too long.",
  "Server|Dieser Ordnername geht nicht.": "This folder name cannot be used.",
  "Server|„{address}“ ist keine E-Mail-Adresse.":
      "“{address}” is not an email address.",
  "Server|Der Absender {address} steht doppelt in der Liste.":
      "The sender {address} is in the list twice.",
  "Server|Absender lassen sich nur Erwachsenen und Kindern zuordnen.":
      "Senders can only be assigned to adults and children.",
  "Server|Höchstens {count} Absender.": "At most {count} senders.",
  "Server|Bitte nur den Server des Postfachs eintragen, z. B. imap.example.com.":
      "Please enter only the server of the mailbox, e.g. imap.example.com.",
  "Server|Das Postfach ließ sich nicht abrufen.":
      "The mailbox could not be checked.",
  "Server|Server, Port, Verschlüsselung oder Benutzername sind geändert: bitte das Passwort des Postfachs erneut eintragen.":
      "Server, port, encryption or user name changed: please enter the password of the mailbox again.",
  "Server|Den prüfenden Mailserver bitte so eintragen, wie er in den E-Mails steht, z. B. mx.example.org.":
      "Please enter the checking mail server as it appears in the emails, e.g. mx.example.org.",
  "Server|Die Einstellungen ließen sich nicht speichern.":
      "The settings could not be saved.",
  "Server|Der Mailserver hat Benutzername oder Passwort dreimal nacheinander abgelehnt. Famio versucht es erst wieder, wenn die Einstellungen gespeichert werden oder jemand „Jetzt prüfen“ wählt.":
      "The mail server rejected the user name or password three times in a row. Famio only tries again when the settings are saved or someone chooses “Check now”.",
  "Server|Die E-Mail ließ sich nicht in angemessener Zeit lesen und liegt weiter im Postfach.":
      "The email could not be read in reasonable time and stays in the mailbox.",
  "Server|Die E-Mail ließ sich nach mehreren Versuchen nicht abrufen und liegt weiter im Postfach.":
      "The email could not be fetched after several attempts and stays in the mailbox.",
  "Server|Der Mailserver {host} ist nicht erreichbar ({error}).":
      "The mail server {host} cannot be reached ({error}).",
  "Server|Die verschlüsselte Verbindung zu {host} kam nicht zustande, etwa weil das Zertifikat nicht gültig ist ({error}).":
      "The encrypted connection to {host} failed, for example because the certificate is not valid ({error}).",
  "Server|Der Mailserver bietet keine Verschlüsselung an; ohne meldet sich Famio nicht an.":
      "The mail server offers no encryption; Famio does not sign in without it.",
  "Server|Der Mailserver hat Benutzername oder Passwort abgelehnt.":
      "The mail server rejected the user name or password.",
  "Server|Den Ordner „{folder}“ gibt es nicht.":
      "The folder “{folder}” does not exist.",
  "Server|Der Mailserver antwortet nicht.": "The mail server does not answer.",
  "Server|Der Abruf hat zu lange gedauert und wurde abgebrochen.":
      "Checking took too long and was stopped.",
  "Server|Der Mailserver hat unerwartet geantwortet.":
      "The mail server gave an unexpected answer.",
  "Server|Der Mailserver nimmt die Anmeldung gerade nicht an; Famio versucht es später wieder.":
      "The mail server does not accept the sign-in right now; Famio tries again later.",
  "Server|E-Mail-Eingang angehalten": "Email inbox stopped",
  "Server|Der Mailserver hat die Anmeldung dreimal abgelehnt. Famio holt keine Mails mehr ab, bis das Passwort in der Server-Verwaltung gespeichert oder „Jetzt prüfen“ gewählt wird.":
      "The mail server rejected the sign-in three times. Famio no longer fetches emails until the password is saved in the server administration or “Check now” is chosen.",
  "Server|{name} (mehr als {count} Anhänge)":
      "{name} (more than {count} attachments)",
  "Server|{name} (größer als {mb} MB)": "{name} (larger than {mb} MB)",
  "Server|E-Mail von {name}": "Email from {name}",
  "Server|Die E-Mail ist zu groß ({mb} MB) und liegt weiter im Postfach.":
      "The email is too large ({mb} MB) and stays in the mailbox.",
  "Server|Die E-Mail ließ sich nicht lesen und liegt weiter im Postfach.":
      "The email could not be read and stays in the mailbox.",
  "Server|Teile der E-Mail wurden ausgelassen.":
      "Parts of the email were left out.",
  "Server|Nicht übernommen: {files}": "Not taken over: {files}",
  "Server|{count} kleine Bilder im Text (etwa Logos) ausgelassen.":
      "{count} small pictures in the text (such as logos) left out.",
  "Server|Von: {sender}": "From: {sender}",
  "Server|Von: {sender}, {date}": "From: {sender}, {date}",
  "Server|In Paperless-ngx gibt es den Tag „{tag}“ nicht.":
      "Paperless-ngx has no tag “{tag}”.",
  "Server|In Paperless-ngx gibt es kein Datumsfeld „{field}“.":
      "Paperless-ngx has no date field “{field}”.",
  "Server|Belegt": "Busy",
  "Server|Bitte mit dem Code aus der Authenticator-App bestätigen.":
      "Please confirm with the code from the authenticator app.",
  "Server|Für dein Konto ist die Zwei-Faktor-Anmeldung Pflicht – bitte in der App einrichten.":
      "Two-factor sign-in is required for your account – please set it up in the app.",
  "Server|Für Gäste nicht verfügbar": "Not available for guests",
  "Server|Nur für Administratoren": "Only for administrators",
  "Server|Dieser Server erlaubt nur verschlüsselte Verbindungen. Bitte die https-Adresse verwenden{port}.":
      "This server only allows encrypted connections. Please use the https address{port}.",
  "Server| (im Heimnetz Port {port})": "(in the home network port {port})",
  "Server|Dieses Dienstkonto darf das nicht ändern ({access})":
      "This service account may not change that ({access})",
  "Server|Content-Type application/json erwartet":
      "Content-Type application/json expected",
  "Server|Anfrage ist zu groß": "Request is too large",
  "Server|Die Anfrage kam nicht vollständig an. Bitte noch einmal versuchen.":
      "The request did not arrive completely. Please try again.",
  "Server|Ungültiger JSON-Body": "Invalid JSON body",
  "Server|Ungültige Anfrage": "Invalid request",
  "Server|Benutzername ist vergeben": "Username is taken",
  "Server|Mitglied nicht gefunden": "Member not found",
  "Server|Der Name fehlt": "The name is missing",
  "Server|Es muss mindestens einen Administrator geben":
      "There must be at least one administrator",
  "Server|Geburtstag als JJJJ-MM-TT oder --MM-TT angeben":
      "Enter the birthday as YYYY-MM-DD or --MM-DD",
  "Server|Die Beziehung muss ein Text sein": "The relationship must be text",
  "Server|Die Beziehung ist zu lang (höchstens {count} Zeichen)":
      "The relationship is too long (at most {count} characters)",
  "Server|Gäste können keine Administratoren sein":
      "Guests cannot be administrators",
  "Server|Dienstkonten können keine Administratoren sein":
      "Service accounts cannot be administrators",
  "Server|Bitte einen Namen angeben (höchstens 60 Zeichen)":
      "Please enter a name (at most 60 characters)",
  "Server|Benutzername: 2–32 Zeichen, nur Buchstaben, Ziffern, . _ -":
      "Username: 2–32 characters, only letters, digits, . _ -",
  "Server|Dieses Passwort ist zu leicht zu erraten. Gut sind drei oder vier zufällige Wörter, etwa mit Bindestrichen dazwischen.":
      "This password is too easy to guess. Three or four random words work well, for example with hyphens in between.",
  "Server|Das Passwort muss mindestens 8 Zeichen haben":
      "The password must have at least 8 characters",
  "Server|Das Passwort darf höchstens 256 Zeichen haben":
      "The password may have at most 256 characters",
  "Server|Ungültige Serveradresse": "Invalid server address",
  "Server|Unter dieser Adresse kennt der Server sich noch nicht. Bitte zuerst einen Erwachsenen, hier sein eigenes Kalender-Profil zu erstellen.":
      "The server does not know itself by this address yet. Please ask an adult to create their own calendar profile here first.",
  "Server|Der Server hat schon {count} Adressen gelernt, mehr nimmt er nicht auf. Bitte eine davon verwenden.":
      "The server has already learned {count} addresses and takes no more. Please use one of them.",
  "Server|Apple Kalender braucht HTTPS: den HTTPS-Port des Servers (FAMIO_TLS_PORT) einschalten oder die Adresse über den Reverse-Proxy verwenden.":
      "Apple Calendar needs HTTPS: turn on the server's HTTPS port (FAMIO_TLS_PORT) or use the address through the reverse proxy.",
  "Server|Apple Kalender": "Apple Calendar",
  "Server|Lege zuerst einen weiteren Administrator an oder übergib die Verwaltung.":
      "First add another administrator or hand over the administration.",
  "Server|Passwort zur Bestätigung falsch":
      "Password for confirmation is wrong",
  "Server|Bestätigungscode falsch": "Confirmation code is wrong",
  "Server|Dein eigenes Passwort änderst du in den Einstellungen.":
      "You change your own password in the settings.",
  "Server|Aktuelles Passwort falsch": "Current password is wrong",
  "Server|Öffentliche Adresse": "Public address",
  "Server|Nicht eingetragen: Die Apps erreichen Famio nur im Heimnetz, und Google oder iCloud können Famio-Kalender nicht abonnieren.":
      "Not set: the apps only reach Famio in the home network, and Google or iCloud cannot subscribe to Famio calendars.",
  "Server|Server-Verwaltung → Einstellungen → Öffentliche Adresse":
      "Server administration → Settings → Public address",
  "Server|{url} ist über HTTPS erreichbar.": "{url} is reachable via HTTPS.",
  "Server|{url} antwortet dem Server nicht. Reverse-Proxy, DNS und Zertifikat prüfen (im Heimnetz kann es auch am Router liegen, der Anfragen an sich selbst nicht zurückleitet).":
      "{url} does not answer the server. Check the reverse proxy, DNS and certificate (in the home network it can also be the router, which does not route requests to itself back).",
  "Server|Reverse-Proxy (z. B. Nginx Proxy Manager)":
      "Reverse proxy (e.g. Nginx Proxy Manager)",
  "Server|Nur verschlüsselt": "Encrypted only",
  "Server|Anmeldung und Daten gehen nur über HTTPS.":
      "Sign-in and data only go over HTTPS.",
  "Server|Klartext aus dem Netz ist erlaubt (FAMIO_REQUIRE_TLS=false). Nur kurz für alte Apps nutzen.":
      "Plain text from the network is allowed (FAMIO_REQUIRE_TLS=false). Only use it briefly for old apps.",
  "Server|FAMIO_REQUIRE_TLS in der Server-Konfiguration":
      "FAMIO_REQUIRE_TLS in the server configuration",
  "Server|Schlüssel getrennt von den Daten": "Key separate from the data",
  "Server|Datenbank und Dateien sind verschlüsselt, der Schlüssel liegt woanders. Die Schlüsseldatei separat sichern!":
      "Database and files are encrypted, the key is somewhere else. Back up the key file separately!",
  "Server|Der Schlüssel liegt im Datenordner: Wer eine Sicherung hat, hat auch den Schlüssel. FAMIO_KEY_FILE auf einen anderen Ort setzen.":
      "The key is in the data folder: whoever has a backup also has the key. Put FAMIO_KEY_FILE somewhere else.",
  "Server|Die Daten sind nicht verschlüsselt.": "The data is not encrypted.",
  "Server|FAMIO_KEY_FILE in der Server-Konfiguration":
      "FAMIO_KEY_FILE in the server configuration",
  "Server|Familie eingeladen": "Family invited",
  "Server|{count} Mitglieder.": "{count} members.",
  "Server|Bisher nur du. Lade die Familie per QR-Code oder Link ein.":
      "Only you so far. Invite the family via QR code or link.",
  "Server|Server-Verwaltung → Benutzer → Mitglied hinzufügen":
      "Server administration → Users → Add member",
  "Server|Zwei-Faktor für dich": "Two-factor for you",
  "Server|Dein Admin-Konto ist mit einem zweiten Faktor geschützt.":
      "Your admin account is protected with a second factor.",
  "Server|Admins sollten einen zweiten Faktor (Authenticator-App) einrichten.":
      "Admins should set up a second factor (authenticator app).",
  "Server|Einstellungen → Anmeldung & Sicherheit":
      "Settings → Sign-in & security",
  "Server|Benachrichtigungen erreichen alle": "Notifications reach everyone",
  "Server|Noch nicht erreichbar: {names}. In deren App die Benachrichtigungen einschalten (Famio-eigene oder ntfy).":
      "Not reachable yet: {names}. Turn on notifications in their app (Famio's own or ntfy).",
  "Server|{url} führt auf diesem Rechner zu ihm selbst statt zum Reverse-Proxy (meist, weil Container oder Rechner so heißen, siehe /etc/hosts). Von außen kann die Adresse trotzdem funktionieren – die App prüft sie dann von deinem Gerät aus.":
      "On this machine {url} leads to the machine itself instead of the reverse proxy (usually because the container or computer has that name, see /etc/hosts). From outside the address may still work – the app then checks it from your device.",
  "Server|Jedes Mitglied mit Famio-App bekommt Alarme und Erinnerungen aufs Handy.":
      "Every member with the Famio app gets alarms and reminders on their phone.",
  "Server|Auf dem iPhone ({names}) geht das vorerst nur mit der ntfy-App.":
      "On the iPhone ({names}) this works only with the ntfy app for now.",
  "Server|Ohne Famio-App: {names}.": "Without the Famio app: {names}.",
  "Server|Einstellungen → Benachrichtigungen (in der jeweiligen App)":
      "Settings → Notifications (in each app)",
  "Server|Sicherung": "Backup",
  "Server|Die eingebaute Sicherung ist aus (FAMIO_BACKUP_DIR=off). Dann muss Proxmox, Home Assistant oder ein anderes Werkzeug das Datenverzeichnis sichern.":
      "The built-in backup is off (FAMIO_BACKUP_DIR=off). Then Proxmox, Home Assistant or another tool must back up the data directory.",
  "Server|FAMIO_BACKUP_DIR in der Server-Konfiguration":
      "FAMIO_BACKUP_DIR in the server configuration",
  "Server|Die letzte nächtliche Sicherung ist geprüft und lässt sich wiederherstellen. Für den Ernstfall eine Kopie außer Haus aufbewahren.":
      "The last nightly backup is checked and can be restored. For emergencies, keep a copy outside the house.",
  "Server|Noch keine Sicherung – die erste entsteht heute Nacht um 3 Uhr oder mit „Jetzt sichern“.":
      "No backup yet – the first is made tonight at 3 a.m. or with “Back up now”.",
  "Server|Die letzte Sicherung ist älter als einen Tag. Fehler: {error}.":
      "The last backup is older than a day. Error: {error}.",
  "Server|keiner gemeldet": "none reported",
  "Server|Die letzte Sicherung ist noch nicht oder nicht erfolgreich geprüft.":
      "The last backup has not been checked yet or not successfully.",
  "Server|Die Prüfung der letzten Sicherung meldet: {problems}.":
      "The check of the last backup reports: {problems}.",
  "Server|In den laufenden Daten fehlt der Inhalt einer Datei.":
      "The contents of one file are missing in the current data.",
  "Server|In den laufenden Daten fehlen die Inhalte von {count} Dateien.":
      "The contents of {count} files are missing in the current data.",
  "Server|Diese Inhalte fehlen schon in den laufenden Daten. Alles Übrige ist gesichert, und die letzte vollständige Sicherung wird aufbewahrt.":
      "These contents are already missing in the current data. Everything else is backed up, and the last complete backup is kept.",
  "Server|Server-Verwaltung → Status → Sicherungen":
      "Server administration → Status → Backups",
  "Server|Bundesland für Feiertage": "Federal state for public holidays",
  "Server|Feiertage und Schulferien erscheinen im Kalender.":
      "Public holidays and school holidays appear in the calendar.",
  "Server|Ohne Bundesland zeigt der Kalender keine Feiertage und Schulferien.":
      "Without a federal state the calendar shows no public or school holidays.",
  "Server|Server-Verwaltung → Einstellungen":
      "Server administration → Settings",
  "Server|Zur Bestätigung „{word}“ eingeben": "Type “{word}” to confirm",
  "Server|Passwort falsch": "Wrong password",
  "Server|Sicherungen sind ausgeschaltet (FAMIO_BACKUP_DIR=off)":
      "Backups are turned off (FAMIO_BACKUP_DIR=off)",
  "Server|Die Sicherung ist fehlgeschlagen: {error}":
      "The backup failed: {error}",
  "Server|Keine Sicherung gefunden": "No backup found",
  "Server|Du kannst dich nicht selbst löschen": "You cannot delete yourself",
  "Server|Server ist bereits eingerichtet": "Server is already set up",
  "Server|Einrichtungscode fehlt oder ist falsch. Er steht im Server-Log (z. B. docker logs famio).":
      "Setup code is missing or wrong. It is in the server log (e.g. docker logs famio).",
  "Server|Benutzername oder Passwort falsch": "Wrong username or password",
  "Server|Die Anmeldung ist abgelaufen. Bitte noch einmal mit Passwort.":
      "The sign-in has expired. Please sign in with the password again.",
  "Server|Der Code stimmt nicht": "The code is wrong",
  "Server|Zwei-Faktor ist schon eingerichtet – zum Wechseln des Handys zuerst ausschalten.":
      "Two-factor is already set up – to change phones, turn it off first.",
  "Server|Für dein Konto ist die Zwei-Faktor-Anmeldung Pflicht.":
      "Two-factor sign-in is required for your account.",
  "Server|Single Sign-On nicht verfügbar": "Single sign-on not available",
  "Server|Zuerst die öffentliche Adresse eintragen: der Anbieter leitet dorthin zurück.":
      "First enter the public address: the provider redirects there.",
  "Server|Unbekannter Umfang": "Unknown scope",
  "Server|Abo nicht gefunden": "Subscription not found",
  "Server|CalDAV nicht verfügbar": "CalDAV not available",
  "Server|Google-Anmeldung abgelaufen – bitte erneut anmelden":
      "Google sign-in expired – please sign in again",
  "Server|Kalender": "Calendar",
  "Server|Zeitraum angeben (from, to; höchstens 400 Tage)":
      "Give a period (from, to; at most 400 days)",
  "Server|Verbundener Kalender": "Connected calendar",
  "Server|Unbekannter Kalender": "Unknown calendar",
  "Server|Export fehlt": "Export missing",
  "Server|Ein Datenexport wird bereits erstellt. Bitte später erneut versuchen.":
      "A data export is already being created. Please try again later.",
  "Server|Die Daten im Export überschreiten das erlaubte Gesamtlimit.":
      "The data in the export exceeds the allowed total limit.",
  "Server|Datei ist größer als {mb} MB": "File is larger than {mb} MB",
  "Server|Datei nicht gefunden": "File not found",
  "Server|Keine Vorschau verfügbar": "No preview available",
  "Server|Einladungen fehlen": "Invitations missing",
  "Server|Diese Einladung gibt es nicht oder sie ist abgelaufen.":
      "This invitation does not exist or has expired.",
  "Server|Listen-Anbindungen fehlen": "List connections missing",
  "Server|Verbindung nicht gefunden": "Connection not found",
  "Server|Standort nicht verfügbar": "Location not available",
  "Server|Jemand": "Someone",
  "Server|{device} · Standort": "{device} · Location",
  "Server|Telefon": "Phone",
  "Server|Diese Mitteilungen sind hier nicht angemeldet":
      "These notifications are not signed in here",
  "Server|Standortfreigabe nicht gefunden": "Location sharing not found",
  "Server|Der Eltern-Code stimmt nicht": "The parents' code is wrong",
  "Server|Nur für Eltern (Administratoren)":
      "Only for parents (administrators)",
  "Server|Ungültiger Zeitplan": "Invalid schedule",
  "Server|Ungültige Standortmeldung": "Invalid location report",
  "Server|Ungültige Position": "Invalid position",
  "Server|Eine Pause dauert 1 Minute bis 7 Tage, oder bis zum Fortsetzen.":
      "A pause lasts from 1 minute to 7 days, or until resumed.",
  "Server|Push nicht verfügbar": "Push not available",
  "Server|Nur Erwachsene": "Adults only",
  "Server|Benachrichtigungen fehlen": "Notifications missing",
  "Server|Benachrichtigung nicht gefunden": "Notification not found",
  "Server|{device} · Benachrichtigungen": "{device} · Notifications",
  "Server|Benachrichtigungen funktionieren 🎉": "Notifications work 🎉",
  "Server|Notfallknopf fehlt": "Emergency button missing",
  "Server|{device} · Notruf": "{device} · Emergency",
  "Server|Position fehlt": "Position missing",
  "Server|Keine Sitzung zum Anmelden": "No session to sign in",
  "Server|Mo": "Mon",
  "Server|Di": "Tue",
  "Server|Mi": "Wed",
  "Server|Do": "Thu",
  "Server|Fr": "Fri",
  "Server|Sa": "Sat",
  "Server|So": "Sun",
  "Server|{weekday}, {day}.{month}.": "{weekday}, {month}/{day}",
  "Server|{day} ganztägig": "{day}, all day",
  "Server|{day} {hour}:{minute} Uhr": "{day} {hour}:{minute}",
  "Server|🚨 SOS von {name}": "🚨 SOS from {name}",
  "Server|{name} braucht Hilfe. Standort in Famio ansehen.":
      "{name} needs help. See the location in Famio.",
  "Server|{name} braucht Hilfe. Der Standort ist noch unbekannt.":
      "{name} needs help. The location is still unknown.",
  "Server|{name} kommt": "{name} is coming",
  "Server|{name} hat den Notfall gesehen und ist unterwegs.":
      "{name} has seen the emergency and is on the way.",
  "Server|Unbekannte Einstellung: {names}": "Unknown setting: {names}",
  "Server|Für Martin oder eine eigene Karte ist eine HTTPS-Kacheladresse nötig":
      "Martin or your own map needs an HTTPS tile address",
  "Server|Öffentliche Adresse muss mit https:// beginnen, z. B. https://famio.example.org":
      "The public address must start with https://, e.g. https://famio.example.org",
  "Server|Unbekannte Zeitzone „{text}“ (Beispiel: Europe/Berlin)":
      "Unknown time zone “{text}” (example: Europe/Berlin)",
  "Server|Kartenanbieter: osm, martin oder custom":
      "Map provider: osm, martin or custom",
  "Server|Bundesland oder Kanton als Kürzel, z. B. NW, AT-9 oder CH-ZH":
      "Federal state or canton as an abbreviation, e.g. NW, AT-9 or CH-ZH",
  "Server|Land als Kürzel: DE, AT oder CH":
      "Country as an abbreviation: DE, AT or CH",
  "Server|Das Bundesland bzw. der Kanton gehört nicht zum gewählten Land":
      "The federal state or canton does not belong to the selected country",
  "Server|Kanton für Feiertage": "Canton for public holidays",
  "Server|Die Feiertage erscheinen im Kalender.":
      "Public holidays appear in the calendar.",
  "Server|Ohne Kanton zeigt der Kalender keine Feiertage.":
      "Without a canton, the calendar shows no public holidays.",
  "Server|Ausblendbar sind: {names}": "Can be hidden: {names}",
  "Server|Zwei-Faktor-Pflicht: off, admins, adults oder all":
      "Two-factor requirement: off, admins, adults or all",
  "Server|Upload-Grenze: 1 bis {max} MB": "Upload limit: 1 to {max} MB",
  "Server|Externe Ziele brauchen eine HTTPS-Adresse ohne Zugangsdaten in der Adresse.":
      "External targets need an HTTPS address without credentials in the address.",
  "Server|Die Adresse {host} zeigt in ein privates Netzwerk. Lokale Ziele müssen vom Server ausdrücklich freigegeben werden.":
      "The address {host} points into a private network. Local targets must be allowed explicitly by the server.",
  "Server|Die Adresse {host} wurde nicht gefunden.":
      "The address {host} was not found.",
  "Server|Ungültige ID: {id}": "Invalid ID: {id}",
  "Server|Eintrag ist zu groß": "Entry is too large",
  "Server|Für dieses Konto nicht verfügbar": "Not available for this account",
  "Server|Notfall nicht gefunden": "Emergency not found",
  "Server|Der Notfall ist beendet": "The emergency has ended",
  "Server|Notfall beendet": "Emergency ended",
  "Server|Der Notfall von {name} ist beendet ({by}).":
      "{name}'s emergency has ended ({by}).",
  "Server|Gerade erst geklingelt – bitte eine Minute warten.":
      "Just rang – please wait a minute.",
  "Server|🔔 {name} sucht dich": "🔔 {name} is looking for you",
  "Server|Bitte melde dich bei {name}.": "Please get in touch with {name}.",
  "Server|Bitte einen kurzen Text": "Please a short text",
  "Server|{name} bittet um einen Check-in": "{name} asks for a check-in",
  "Server|Tippe in Famio auf „Check-in“, damit {name} weiß, wo du bist und dass alles ok ist.":
      "Tap “Check-in” in Famio so that {name} knows where you are and that everything is okay.",
  "Server|Bitte um einen Check-in": "Please check in",
  "Server|🔋 {name}s Handy hat {battery} % Akku":
      "🔋 {name}'s phone has {battery} % battery",
  "Server|Bald kann Famio {name}s Standort nicht mehr zeigen.":
      "Famio will soon no longer be able to show {name}'s location.",
  "Server|Akku fast leer": "Battery almost empty",
  "Server|{name}s Handy meldet sich nicht": "{name}'s phone is not reporting",
  "Server|Seit {days} Tagen kommt kein Standort, obwohl das Teilen an ist. Bitte Famio auf dem Handy einmal öffnen: Nach einem Neustart oder einer neuen Installation startet das Handy die App sonst oft nicht von selbst.":
      "No location for {days} days although sharing is on. Please open Famio on the phone once: after a restart or a new installation the phone often does not start the app by itself.",
  "Server|Ein Handy meldet sich nicht": "A phone is not reporting",
  "Server|Noch nicht angekommen": "Not arrived yet",
  "Server|Ankunft unklar": "Arrival unclear",
  "Server|{name} ist noch nicht bei „{place}“ angekommen (erwartet bis {time}).":
      "{name} has not arrived at “{place}” yet (expected by {time}).",
  "Server|Ob {name} bei „{place}“ angekommen ist (erwartet bis {time}), ist unklar: {reason}":
      "Whether {name} has arrived at “{place}” (expected by {time}) is unclear: {reason}",
  "Server|Eine erwartete Ankunft fehlt": "An expected arrival is missing",
  "Server|Angekommen": "Arrived",
  "Server|{name} ist bei „{place}“ angekommen ({time}).":
      "{name} has arrived at “{place}” ({time}).",
  "Server|Die Standortfreigabe ist pausiert.": "Location sharing is paused.",
  "Server|Das Handy teilt gerade keinen Standort.":
      "The phone is not sharing a location right now.",
  "Server|Der letzte genaue Standort ist von {time}.":
      "The last precise location is from {time}.",
  "Server|Heute kam noch kein genauer Standort.":
      "No precise location has come in today.",
  "Server|Später angekommen": "Arrived late",
  "Server|{name} ist erst um {arrived} bei „{place}“ angekommen (erwartet bis {time}).":
      "{name} only arrived at “{place}” at {arrived} (expected by {time}).",
  "Server|Ob an diesem Tag Schule ist, weiß Famio nicht: Die Schulferien dafür fehlen.":
      "Famio does not know whether there is school that day: the school holidays for it are missing.",
  "Server|Mehrere Geräte teilen den Standort; Famio wertet nur eines aus.":
      "Several devices share the location; Famio only evaluates one.",
  "Server|Ein Standort von {time} liegt nahe bei „{place}“, ist aber zu ungenau.":
      "A location from {time} lies close to “{place}” but is too imprecise.",
  "Server|Ankunft wird erwartet": "Arrival expected",
  "Server|{name} hat eingerichtet, dass die anderen Erwachsenen erfahren, wenn du nicht bis {time} bei „{place}“ bist.":
      "{name} has set up that the other adults are told if you are not at “{place}” by {time}.",
  "Server|Dienstkonten legt ein Admin direkt an":
      "An admin creates service accounts directly",
  "Server|Diese Einladung wurde gerade schon benutzt.":
      "This invitation has just been used.",
  "Server|Der Speicherplatz der Familie ist ausgeschöpft.":
      "The family's storage space is used up.",
  "Server|Leere Datei": "Empty file",
  "Server|Der Code braucht 4 bis 32 Zeichen ohne Leerzeichen":
      "The code needs 4 to 32 characters without spaces",
  "Server|Es ist noch kein Eltern-Code festgelegt. Ein Administrator kann ihn unter Einstellungen → Server festlegen.":
      "No parents' code has been set yet. An administrator can set it under Settings → Server.",
  "Server|Bitte die Einrichtung neu beginnen": "Please start the setup again",
  "Server|Der Code stimmt nicht. Uhrzeit von Handy und Server prüfen.":
      "The code is wrong. Check the time on the phone and the server.",
  "Server|Anbieter-Adresse muss mit https:// beginnen":
      "The provider address must start with https://",
  "Server|Client-ID fehlt": "Client ID missing",
  "Server|Client-Secret fehlt": "Client secret missing",
  "Server|Single Sign-On ist auf diesem Server nicht eingerichtet":
      "Single sign-on is not set up on this server",
  "Server|Bitte gleich noch einmal": "Please try again in a moment",
  "Server|Bitte die Anmeldung in dem Browser bestätigen, in dem du dich gerade angemeldet hast.":
      "Please confirm the sign-in in the browser you just signed in with.",
  "Server|Diese Anmeldung ist abgelaufen. Bitte in der App neu starten.":
      "This sign-in has expired. Please start again in the app.",
  "Server|Der Anbieter hat die Anmeldung abgelehnt ({error}).":
      "The provider refused the sign-in ({error}).",
  "Server|Kein Code erhalten": "No code received",
  "Server|Dieses Anmeldekonto gehört schon zu einem anderen Mitglied.":
      "This sign-in account already belongs to another member.",
  "Server|Verknüpft. Du kannst dieses Fenster schließen.":
      "Linked. You can close this window.",
  "Server|Ein Gerät": "A device",
  "Server|Das Gerät „{device}“": "The device “{device}”",
  "Server|{who} möchte dein Anmeldekonto mit seinem Famio-Konto verknüpfen.":
      "{who} wants to link your sign-in account with its Famio account.",
  "Server|{who} möchte sich mit deinem Famio-Konto anmelden.":
      "{who} wants to sign in with your Famio account.",
  "Server|Nur bestätigen, wenn du das gerade selbst in der Famio-App gestartet hast. Hat dir jemand diesen Link geschickt, schließe das Fenster.":
      "Only confirm if you just started this yourself in the Famio app. If someone sent you this link, close the window.",
  "Server|Code aus der Famio-App": "Code from the Famio app",
  "Server|Bestätigen": "Confirm",
  "Server|Zu oft ein falscher Code. Bitte in der App neu starten.":
      "Wrong code too many times. Please start again in the app.",
  "Server|Der Code stimmt nicht. Bitte den Code aus der Famio-App eingeben.":
      "The code is not right. Please enter the code from the Famio app.",
  "Server|Zu diesem Anmeldekonto gibt es kein Famio-Konto. Zuerst in der App anmelden und unter Einstellungen → Anmeldung & Sicherheit „Single Sign-On verknüpfen“.":
      "There is no Famio account for this sign-in account. First sign in in the app and choose “Link single sign-on” under Settings → Sign-in & security.",
  "Server|Angemeldet. Du kannst dieses Fenster schließen und zu Famio zurückkehren.":
      "Signed in. You can close this window and return to Famio.",
  "Server|Anmeldung abgelaufen. Bitte neu starten.":
      "Sign-in expired. Please start again.",
  "Server|Anbieter antwortet nicht wie erwartet (HTTP {status} für {url})":
      "The provider does not answer as expected (HTTP {status} for {url})",
  "Server|Anbieter nicht erreichbar ({url}): {error}":
      "Provider not reachable ({url}): {error}",
  "Server|Unvollständige OpenID-Konfiguration ({key})":
      "Incomplete OpenID configuration ({key})",
  "Server|Anbieter nicht erreichbar: {error}":
      "Provider not reachable: {error}",
  "Server|Der Anbieter hat den Code nicht angenommen (HTTP {status}). Client-ID, Secret und Weiterleitungs-Adresse prüfen.":
      "The provider did not accept the code (HTTP {status}). Check client ID, secret and redirect address.",
  "Server|Kein ID-Token erhalten": "No ID token received",
  "Server|Ungültiges ID-Token": "Invalid ID token",
  "Server|ID-Token ungültig (Aussteller, Empfänger, Ablauf oder nonce)":
      "ID token invalid (issuer, audience, expiry or nonce)",
  "Server|Bitte die HTTPS-Adresse des ntfy-Themas angeben, z. B. https://ntfy.sh/famio-geheimer-name":
      "Please enter the HTTPS address of the ntfy topic, e.g. https://ntfy.sh/famio-secret-name",
  "Server|Höchstens 10 Geräte": "At most 10 devices",
  "Server|Gerät": "Device",
  "Server|Gerät nicht gefunden": "Device not found",
  "Server|Push-Benachrichtigungen funktionieren 🎉":
      "Push notifications work 🎉",
  "Server|Neuer Check-in": "New check-in",
  "Server|Neue Ortsmeldung": "New place notification",
  "Server|Anhang": "Attachment",
  "Server|{name} · Familie": "{name} · Family",
  "Server|Neue Nachricht": "New message",
  "Server|{count} neue Nachrichten, zuletzt: {text}":
      "{count} new messages, last: {text}",
  "Server|{count} neue Nachrichten": "{count} new messages",
  "Server|{count} weitere Änderungen von {name}":
      "{count} more changes by {name}",
  "Server|Weitere Änderungen in Famio": "More changes in Famio",
  "Server|Einkauf bei {place}": "Shopping at {place}",
  "Server|{count} offen: {items}": "{count} open: {items}",
  "Server|Offene Einkäufe": "Open shopping items",
  "Server|Famio läuft bald ab": "Famio expires soon",
  "Server|Auf „{device}“ von {name} öffnet sich Famio ab {when} nicht mehr. Das iPhone an den Mac anschließen und Famio neu installieren.":
      "On “{device}” of {name}, Famio no longer opens from {when}. Connect the iPhone to the Mac and reinstall Famio.",
  "Server|Famio {version} ist da": "Famio {version} is here",
  "Server|Auf einem deiner Geräte läuft noch eine ältere Famio-Version. Dort diese Mitteilung antippen oder in Famio unter Einstellungen → Über Famio „Nach Updates suchen“ wählen.":
      "One of your devices still runs an older Famio version. Tap this notice there, or choose “Check for updates” in Famio under Settings → About Famio.",
  "Server|{name} ist unterwegs nach {place}, ca. {time} da":
      "{name} is on the way to {place}, there at about {time}",
  "Server|Jemand ist unterwegs": "Someone is on the way",
  "Server|Ungültige Adresse": "Invalid address",
  "Server|Die Seite antwortet mit {code}.": "The page answers with {code}.",
  "Server|Das ist keine Webseite.": "That is not a web page.",
  "Server|Die Seite ist zu groß.": "The page is too large.",
  "Server|Die Seite antwortet nicht.": "The page does not answer.",
  "Server|Das ist kein Bild.": "That is not an image.",
  "Server|Das Bild ist zu groß.": "The image is too large.",
  "Server|Zu viele Weiterleitungen.": "Too many redirects.",
  "Server|Die Seite ist nicht erreichbar.": "The page cannot be reached.",
  "Server|Gerade werden zu viele Seiten abgerufen. Bitte gleich noch einmal versuchen.":
      "Too many pages are being fetched right now. Please try again in a moment.",
  "Server|Neue Anmeldung bei Famio": "New sign-in to Famio",
  "Server|Angemeldet auf: {device}. Warst du das nicht? Unter Einstellungen → Meine Geräte „Das war ich nicht“ wählen.":
      "Signed in on: {device}. Not you? Choose “That wasn't me” under Settings → My devices.",
  "Server|unbekanntes Gerät": "unknown device",
  "Server|Neue Aufgabe für dich": "New task for you",
  "Server|Kommentar zu „{title}“": "Comment on “{title}”",
  "Server|Neuer Kommentar zu einem Termin": "New comment on an event",
  "Server|Neuer Termin: {title}": "New event: {title}",
  "Server|Neuer Termin für dich": "New event for you",
  "Server|Termin geändert: {title}": "Event changed: {title}",
  "Server|Termin geändert": "An event has changed",
  "Server|Abgesagt: {title}": "Cancelled: {title}",
  "Server|Termin abgesagt": "An event was cancelled",
  "Server|statt {title}": "instead of {title}",
  "Server|Nicht mehr dabei": "No longer taking part",
  "Server|Du bist für eine Fahrt eingetragen": "You are down for a lift",
  "Server|Du bringst": "You drop off",
  "Server|Du holst ab": "You pick up",
  "Server|Du bringst und holst ab": "You drop off and pick up",
  "Server|Du bringst nicht mehr": "You no longer drop off",
  "Server|Du holst nicht mehr ab": "You no longer pick up",
  "Server|Du bringst und holst nicht mehr ab":
      "You no longer drop off and pick up",
  "Server|Bringen: {name}": "Dropping off: {name}",
  "Server|Abholen: {name}": "Picking up: {name}",
  "Server|Ort: {place}": "Place: {place}",
  "Server|Ende: {time}": "End: {time}",
  "Server|Entfällt: {dates}": "Cancelled: {dates}",
  "Server|Wiederholung geändert": "Repetition changed",
  "Server|alle Termine der Serie": "all events of the series",
  "Server|Bitte zusagen oder absagen": "Please accept or decline",
  "Server|{name} wünscht sich: {title} ({points} Punkte)":
      "{name} wishes for: {title} ({points} points)",
  "Server|Bitte bestätigen": "Please confirm",
  "Server|Eine Anfrage bei den Ämtern wartet": "A chores request is waiting",
  "Server|Deine Abwesenheit": "Your absence",
  "Server|{name} hat eine Abwesenheit für dich eingetragen":
      "{name} entered an absence for you",
  "Server|{name} hat deine Abwesenheit geändert": "{name} changed your absence",
  "Server|{name} hat eine Abwesenheit von dir gelöscht":
      "{name} deleted an absence of yours",
  "Server|Deine Abwesenheit wurde geändert": "Your absence was changed",
  "Server|Bestätigt 👍": "Confirmed 👍",
  "Server|Leider abgelehnt": "Unfortunately declined",
  "Server|{title} ({sign}{points} Punkte)": "{title} ({sign}{points} points)",
  "Server|Deine Anfrage wurde bestätigt": "Your request was confirmed",
  "Server|Deine Anfrage wurde abgelehnt": "Your request was declined",
  "Server|Push-Server antwortet {status}": "Push server answers {status}",
  "Server|Push-Server nicht erreichbar": "Push server not reachable",
  "Server|Passkey": "Passkey",
  "Server|Der Passkey konnte nicht geprüft werden. Bitte noch einmal.":
      "The passkey could not be verified. Please try again.",
  "Server|Anmeldung mit Passkey fehlgeschlagen":
      "Signing in with the passkey failed",
  "Server|Passkeys gehen nur in der Web-App über HTTPS.":
      "Passkeys only work in the web app over HTTPS.",
  "Server|Dieser Browser nutzt einen unbekannten Push-Dienst":
      "This browser uses an unknown push service",
  "Server|Ungültige Schlüssel": "Invalid keys",
  "Server|Browser": "Browser",
  "Server|Der Browser hat die Benachrichtigungen abbestellt":
      "The browser has turned notifications off",
  "Server|Listen-Anbindungen sind in der Server-Verwaltung ausgeschaltet.":
      "List connections are turned off in the server administration.",
  "Server|Die Client-ID (Anwendungs-ID) hat die Form 00000000-0000-0000-0000-000000000000.":
      "The client ID (application ID) has the form 00000000-0000-0000-0000-000000000000.",
  "Server|Anmeldung nicht gefunden": "Sign-in not found",
  "Server|Bring! kennt nur Einkaufslisten.":
      "Bring! only knows shopping lists.",
  "Server|Diese Einkaufsliste gibt es nicht.":
      "This shopping list does not exist.",
  "Server|{provider} hat eine zu große Antwort geliefert.":
      "{provider} sent a response that is too large.",
  "Server|Keine Verbindung zu {provider}.": "No connection to {provider}.",
  "Server|{provider} antwortet nicht rechtzeitig.":
      "{provider} did not respond in time.",
  "Server|Unerwarteter Fehler beim Abgleich mit {provider}.":
      "Unexpected error while syncing with {provider}.",
  "Server|die Famio-Liste gibt es nicht mehr":
      "the Famio list no longer exists",
  "Server|Famio {famio}, dort {remote} Einträge; {sent} gesendet, {taken} übernommen, {deleted} gelöscht":
      "Famio {famio}, there {remote} entries; {sent} sent, {taken} taken over, {deleted} deleted",
  "Server|, {merged} doppelte zusammengeführt": ", {merged} duplicates merged",
  "Server|„{title}“ ist zu groß für Famio und wurde nicht übernommen.":
      "“{title}” is too large for Famio and was not taken over.",
  "Server|{count} Einträge sind zu groß für Famio und wurden nicht übernommen, zum Beispiel „{title}“.":
      "{count} entries are too large for Famio and were not taken over, for example “{title}”.",
  "Server|, {count} zu groß für Famio": ", {count} too large for Famio",
  "Server|Bring! hat E-Mail-Adresse oder Passwort nicht angenommen.":
      "Bring! did not accept the email address or password.",
  "Server|Bring! antwortet mit Fehler {status}.":
      "Bring! answers with error {status}.",
  "Server|Die Anmeldung bei Bring! ist abgelaufen. Bitte neu verbinden.":
      "The Bring! sign-in has expired. Please connect again.",
  "Server|Bring! hat die Liste in einem unbekannten Format geliefert (Felder: {fields}).":
      "Bring! delivered the list in an unknown format (fields: {fields}).",
  "Server|Microsoft lehnt die Anmeldung ab: {error}. Stimmt die Client-ID, und sind öffentliche Clients erlaubt?":
      "Microsoft refuses the sign-in: {error}. Is the client ID right, and are public clients allowed?",
  "Server|Der Code ist abgelaufen. Bitte neu beginnen.":
      "The code has expired. Please start again.",
  "Server|Microsoft hat die Anmeldung nicht bestätigt ({error}).":
      "Microsoft did not confirm the sign-in ({error}).",
  "Server|Die Anmeldung bei Microsoft ist abgelaufen. Bitte neu verbinden.":
      "The Microsoft sign-in has expired. Please connect again.",
  "Server|Microsoft hat den Zugriff abgelehnt. Bitte neu verbinden.":
      "Microsoft refused access. Please connect again.",
  "Server|Microsoft To Do antwortet mit Fehler {status}.":
      "Microsoft To Do answers with error {status}.",
  "Server|Zugriff verweigert (HTTP {status}). Ist es die geheime/öffentliche ICS-Adresse?":
      "Access denied (HTTP {status}). Is it the secret/public ICS address?",
  "Server|Kalender nicht gefunden (HTTP 404)": "Calendar not found (HTTP 404)",
  "Server|Abruf fehlgeschlagen (HTTP {code})": "Fetching failed (HTTP {code})",
  "Server|Unter dieser Adresse liegt keine Kalenderdatei (ICS)":
      "There is no calendar file (ICS) at this address",
  "Server|Der Kalender enthält Wiederholungen, die sich nicht in angemessener Zeit berechnen lassen":
      "The calendar contains repetitions that cannot be worked out in reasonable time",
  "Server|Die Kalenderdatei konnte nicht gelesen werden":
      "The calendar file could not be read",
  "Server|Zeitüberschreitung beim Abruf": "Timeout while fetching",
  "Server|Server nicht erreichbar ({message})":
      "Server not reachable ({message})",
  "Server|Ungültige Adresse oder Daten: {message}":
      "Invalid address or data: {message}",
  "Server|Import fehlgeschlagen: {error}": "Import failed: {error}",
  "Server|Adresse muss mit https:// oder webcal:// beginnen":
      "The address must start with https:// or webcal://",
  "Server|Kalenderdatei ist größer als 10 MB":
      "The calendar file is larger than 10 MB",
  "Server|Zu viele Weiterleitungen beim Kalenderabruf":
      "Too many redirects while fetching the calendar",
  "Server|Bitte einen Namen angeben": "Please enter a name",
  "Server|Zeitüberschreitung bei {host}": "Timeout at {host}",
  "Server|{host} nicht erreichbar ({message})":
      "{host} not reachable ({message})",
  "Server|Verschlüsselung zu {host} fehlgeschlagen (Zertifikat?)":
      "Encryption to {host} failed (certificate?)",
  "Server|Verbindung zu {host}: {message}": "Connection to {host}: {message}",
  "Server|Antwort von {host} ist zu groß": "Answer from {host} is too large",
  "Server|Anmeldung bei {host} fehlgeschlagen – Benutzername oder (App-)Passwort prüfen":
      "Sign-in at {host} failed – check the username or (app) password",
  "Server|{host} verweist auf {other}. Dorthin schickt Famio das Passwort nicht von selbst. Stimmt die Adresse, trage sie direkt ein.":
      "{host} refers to {other}. Famio does not send the password there on its own. If that address is right, enter it directly.",
  "Server|Zu viele Weiterleitungen": "Too many redirects",
  "Server|Unerwartete Antwort von {host} (HTTP {status})":
      "Unexpected answer from {host} (HTTP {status})",
  "Server|Keine Kalender gefunden": "No calendars found",
  "Server|Unter dieser Adresse wurde kein CalDAV-Konto gefunden":
      "No CalDAV account was found at this address",
  "Server|Termin konnte nicht gespeichert werden (HTTP {status})":
      "Event could not be saved (HTTP {status})",
  "Server|Termin konnte nicht gelöscht werden (HTTP {status})":
      "Event could not be deleted (HTTP {status})",
  "Server|Ungültige Antwort des Kalenderservers":
      "Invalid answer from the calendar server",
  "Server|Google hat keinen dauerhaften Zugang erteilt. Bitte die Verbindung unter myaccount.google.com → Sicherheit → Drittanbieter-Apps entfernen und erneut anmelden.":
      "Google did not grant lasting access. Please remove the connection under myaccount.google.com → Security → Third-party apps and sign in again.",
  "Server|Google verweigert den Zugriff: Im Cloud-Projekt „Google Calendar API“ und „CalDAV API“ aktivieren.":
      "Google refuses access: enable “Google Calendar API” and “CalDAV API” in the cloud project.",
  "Server|Kalenderliste von Google nicht abrufbar (HTTP {status})":
      "Calendar list from Google not available (HTTP {status})",
  "Server|Google antwortet nicht": "Google does not answer",
  "Server|Google nicht erreichbar: {message}":
      "Google not reachable: {message}",
  "Server|Der Google-Zugang ist abgelaufen oder wurde widerrufen – bitte neu anmelden. (Im Cloud-Projekt den Veröffentlichungsstatus auf „In Produktion“ stellen, sonst endet er nach 7 Tagen.)":
      "The Google access has expired or was revoked – please sign in again. (In the cloud project, set the publishing status to “In production”, otherwise it ends after 7 days.)",
  "Server|Client-ID oder Client-Secret stimmt nicht":
      "Client ID or client secret is wrong",
  "Server|Google-Anmeldung fehlgeschlagen ({error})":
      "Google sign-in failed ({error})",
  "Server|Keine Kalender für Termine gefunden": "No calendars for events found",
  "Server|Benutzername und Passwort angeben": "Enter username and password",
  "Server|Abgleich fehlgeschlagen: {error}": "Sync failed: {error}",
  "Server|Kein Termin (VEVENT) enthalten": "Contains no event (VEVENT)",
  "Server|Keine Kalenderdatei übergeben.": "No calendar file was sent.",
  "Server|Unbekannter Punkt": "Unknown step",
  "Server|Das Datum liegt zu weit zurück oder zu weit in der Zukunft":
      "The date is too far in the past or in the future",
  "Server|Die Datei enthält keine Termine.": "The file contains no events.",
  "Server|Bitte eine Adresse wie https://caldav.icloud.com angeben":
      "Please enter an address like https://caldav.icloud.com",
  "Server|Anmeldung mit Benutzername und App-Passwort nötig":
      "Sign-in with username and app password needed",
  "Server|Ungültiges XML": "Invalid XML",
  "Server|Termine der Familie aus Famio": "The family's events from Famio",
  "Server|Aufgaben der Familie aus Famio": "The family's tasks from Famio",
  "Server|Einkauf": "Shopping",
  "Server|Einkaufsliste aus Famio": "Shopping list from Famio",
  "Server|Leere Anfrage": "Empty request",
  "Server|{reason} – bitte den Termin in Famio anlegen.":
      "{reason} – please create the event in Famio.",
  "Server|Nicht unterstützt": "Not supported",
  "Server|Diese Liste nimmt nur Aufgaben (VTODO) an.":
      "This list only accepts tasks (VTODO).",
  "Server|files.db fehlt": "files.db is missing",
  "Server|famio.db fehlt": "famio.db missing",
  "Server|famio.db beschädigt: {check}": "famio.db damaged: {check}",
  "Server|famio.db lässt sich mit dem Datenschlüssel nicht öffnen ({message})":
      "famio.db cannot be opened with the data key ({message})",
  "Server|Keine Mitglieder in der Sicherung": "No members in the backup",
  "Server|files.db beschädigt: {check}": "files.db damaged: {check}",
  "Server|1 Datei ohne Inhalt in files.db":
      "1 file without content in files.db",
  "Server|{missing} Dateien ohne Inhalt in files.db":
      "{missing} files without content in files.db",
  "Server|files.db lässt sich mit dem Datenschlüssel nicht öffnen ({message})":
      "files.db cannot be opened with the data key ({message})",
  "Server|Deutlich weniger Einträge als jetzt ({records} statt {live}) – seit der Sicherung kam viel dazu, oder es fehlt etwas.":
      "Far fewer entries than now ({records} instead of {live}) – a lot was added since the backup, or something is missing.",
  "Server|Sicherung läuft bereits": "Backup is already running",
  "Server|Zu wenig Speicherplatz für die Sicherung: frei {free} MB, nötig etwa {needed} MB":
      "Not enough space for the backup: {free} MB free, about {needed} MB needed",
  "Server|Nur über die Seitenleiste von Home Assistant.":
      "Only through the Home Assistant sidebar.",
  "Server|Der Famio-Server ({upstream}) ist nicht erreichbar.":
      "The Famio server ({upstream}) is not reachable.",
  "Server|Der Server läuft. Verbinde die Famio-App mit dieser Adresse:":
      "The server is running. Connect the Famio app to this address:",
  "Server|Hallo {name}!": "Hello {name}!",
  "Server|Die Famio-App verbindest du mit:": "Connect the Famio app to:",
  "Server|Benutzername:": "Username:",
  "Server|Passwort ändern": "Change password",
  "Server|Passwort für die App festlegen": "Set a password for the app",
  "Server|Gespeichert.": "Saved.",
  "Server|Aktuelles Passwort": "Current password",
  "Server|Neues Passwort (min. 8 Zeichen)": "New password (min. 8 characters)",
  "Server|Speichern": "Save",
  "Server|Port in den Add-on-Einstellungen änderbar":
      "Port can be changed in the add-on settings",
  "Server|← Zurück zu Famio": "← Back to Famio",
  "Server|Famio im Browser öffnen": "Open Famio in the browser",
  "Server|Konto löschen": "Delete account",
  "Server|Famio-Konto löschen": "Delete Famio account",
  "Server|Du kannst dein Famio-Konto selbst löschen. Dabei werden Zugang, Sitzungen und persönliche Verbindungen entfernt, ebenso alles, was nur du sehen konntest; gemeinsam genutzte Familieneinträge bleiben für die anderen Mitglieder erhalten.":
      "You can delete your Famio account yourself. This removes the access, sessions and personal connections, and everything only you could see; shared family entries stay for the other members.",
  "Server|Bei Famio anmelden und Konto löschen":
      "Sign in to Famio and delete the account",
  "Server|Bitte Famio im Browser oder in der App öffnen und unter Einstellungen → Mein Konto löschen fortfahren.":
      "Please open Famio in the browser or in the app and continue under Settings → Delete my account.",
  "Server|Zur Bestätigung brauchst du dein Passwort und, falls aktiviert, deinen Zwei-Faktor-Code. Als letzter Administrator musst du die Verwaltung zuerst an ein anderes Mitglied übertragen.":
      "To confirm, you need your password and, if enabled, your two-factor code. As the last administrator, you must first hand over the administration to another member.",
  "Server|Der Kopplungscode ist ungültig oder abgelaufen.":
      "The pairing code is invalid or has expired.",
  'Client|Die Datei überschreitet die Größenbegrenzung für diese Übertragung.':
      'The file exceeds the size limit for this transfer.',
  'Client|Übertragung abgebrochen': 'Transfer cancelled',
  'Client|Das geht nur mit einem Famio-Server. Famio läuft auf diesem Gerät ohne Server.':
      'This needs a Famio server. Famio runs on this device without a server.',
  'Client|Die Datei lässt sich nicht lesen. Ist sie noch vorhanden? Bitte noch einmal auswählen.':
      'The file cannot be read. Is it still there? Please choose it again.',
  "Client|Die Datei konnte nicht gespeichert oder geöffnet werden. Bitte Speicherplatz und Zugriffsrechte prüfen.":
      "The file could not be saved or opened. Please check free space and access permissions.",
  "Server|Dienstkonten entfernt ein Administrator.":
      "Service accounts are removed by an administrator.",
  "Server|Neues Familienmitglied": "New family member",
  "Server|{name} hat Famio über Home Assistant geöffnet und ist als Gast dabei. Die Rolle legst du in der Server-Verwaltung fest.":
      "{name} opened Famio through Home Assistant and has joined as a guest. You set their role in the server administration.",
  "Server|Nur für Erwachsene": "For adults only",
  "Server|Daten der Familie exportiert": "Family data exported",
  "Server|{name} hat alle Daten der Familie exportiert, auch private Einträge.":
      "{name} exported all of the family's data, private entries included.",
  "Server|Kinderkonten entfernt ein Erwachsener in der Server-Verwaltung.":
      "An adult removes a child's account in the server administration.",
  "Server|Dieses Konto wurde vom Server entfernt.":
      "This account was removed from the server.",
  "FamilyCountry.de": "Germany",
  "FamilyCountry.at": "Austria",
  "FamilyCountry.ch": "Switzerland",
  "AustrianState.b": "Burgenland",
  "AustrianState.k": "Carinthia",
  "AustrianState.n": "Lower Austria",
  "AustrianState.o": "Upper Austria",
  "AustrianState.s": "Salzburg",
  "AustrianState.st": "Styria",
  "AustrianState.t": "Tyrol",
  "AustrianState.v": "Vorarlberg",
  "AustrianState.w": "Vienna",
  "Holiday|Staatsfeiertag": "National Holiday (Labour Day)",
  "Holiday|Nationalfeiertag": "Austrian National Day",
  "Holiday|Mariä Empfängnis": "Immaculate Conception",
  "Holiday|Stefanitag": "St. Stephen's Day",
  "PregnancyTask|Für die ersten Untersuchungen nach der Geburt und die weiteren Vorsorgen.":
      "For the first examinations after birth and the later check-ups.",
  "ChecklistItem|Vorsorgeunterlagen der Schwangerschaft, Versicherungskarte, Ausweis":
      "Pregnancy check-up records, insurance card, ID",
  "ChecklistItem|Geburt beim Standesamt bzw. Zivilstandsamt anzeigen (oft über die Klinik)":
      "Register the birth at the registry office (often done by the hospital)",
  "ChecklistItem|Krankenversicherung des Babys klären":
      "Sort out the baby's health insurance",
  "ChecklistItem|Familienleistungen prüfen und beantragen":
      "Check and apply for family benefits",
  "ChecklistItem|Arbeitgeber informieren": "Inform your employer",
  "ChecklistItem|Ersten Termin beim Kinderarzt vereinbaren":
      "Book the first appointment with the pediatrician",
  "SwissCanton.zh": "Zurich",
  "SwissCanton.be": "Bern",
  "SwissCanton.lu": "Lucerne",
  "SwissCanton.ur": "Uri",
  "SwissCanton.sz": "Schwyz",
  "SwissCanton.ow": "Obwalden",
  "SwissCanton.nw": "Nidwalden",
  "SwissCanton.gl": "Glarus",
  "SwissCanton.zg": "Zug",
  "SwissCanton.fr": "Fribourg",
  "SwissCanton.so": "Solothurn",
  "SwissCanton.bs": "Basel-Stadt",
  "SwissCanton.bl": "Basel-Landschaft",
  "SwissCanton.sh": "Schaffhausen",
  "SwissCanton.ar": "Appenzell Ausserrhoden",
  "SwissCanton.ai": "Appenzell Innerrhoden",
  "SwissCanton.sg": "St. Gallen",
  "SwissCanton.gr": "Graubünden",
  "SwissCanton.ag": "Aargau",
  "SwissCanton.tg": "Thurgau",
  "SwissCanton.ti": "Ticino",
  "SwissCanton.vd": "Vaud",
  "SwissCanton.vs": "Valais",
  "SwissCanton.ne": "Neuchâtel",
  "SwissCanton.ge": "Geneva",
  "SwissCanton.ju": "Jura",
  "Holiday|Weihnachten": "Christmas Day",
  "Holiday|Berchtoldstag": "St. Berchtold's Day",
  "Holiday|Josefstag": "St. Joseph's Day",
  "Holiday|Auffahrt": "Ascension Day",
  "Holiday|Bundesfeier": "Swiss National Day",
  "Holiday|Bettagsmontag": "Federal Fast Monday",
  "Holiday|Stephanstag": "St. Stephen's Day",
  "Holiday|Näfelser Fahrt": "Näfels Pilgrimage",
  "Holiday|Bruder-Klausen-Fest": "Feast of St. Nicholas of Flüe",
  "Holiday|Peter und Paul": "Saints Peter and Paul",
  "Holiday|Gedenktag des Jura-Plebiszits": "Jura Plebiscite Day",
  "Holiday|Jahrestag der Republik Neuenburg": "Neuchâtel Republic Day",
  "Holiday|Genfer Bettag": "Geneva Fast",
  "Holiday|Wiederherstellung der Republik Genf":
      "Restoration of the Geneva Republic",
  "SchoolHolidayPeriod|Semesterferien": "Semester holidays",
  "SchoolHolidayPeriod|Semesterferien (vorläufig)":
      "Semester holidays (provisional)",
  "SchoolHolidayPeriod|Osterferien": "Easter holidays",
  "SchoolHolidayPeriod|Pfingstferien": "Whitsun holidays",
  "SchoolHolidayPeriod|Sommerferien": "Summer holidays",
  "SchoolHolidayPeriod|Herbstferien": "Autumn holidays",
  "SchoolHolidayPeriod|Weihnachtsferien": "Christmas holidays",
  "SchoolHolidayPeriod|Allerseelen (schulfrei)": "All Souls' Day (no school)",
  "SchoolHolidayPeriod|Hl. Martin (schulfrei)": "St. Martin (no school)",
  "SchoolHolidayPeriod|Hl. Josef (schulfrei)": "St. Joseph (no school)",
  "SchoolHolidayPeriod|Hl. Leopold (schulfrei)": "St. Leopold (no school)",
  "SchoolHolidayPeriod|Hl. Florian (schulfrei)": "St. Florian (no school)",
  "SchoolHolidayPeriod|Hl. Rupert (schulfrei)": "St. Rupert (no school)",
  "SchoolHolidayPeriod|Tag der Volksabstimmung (schulfrei an Pflichtschulen)":
      "Carinthian Plebiscite Day (no school at compulsory schools)",
  "Server|Betreuung nicht verfügbar": "Care access not available",
  "Server|Diesen Betreuungszugang gibt es nicht":
      "This care access does not exist",
  "Server|Das Ende der Betreuung muss in der Zukunft liegen":
      "The end of the care access must be in the future",
  "Server|Die Betreuung muss vor ihrem Ende beginnen":
      "The care access must begin before it ends",
  "Server|Eine Betreuung beginnt höchstens {days} Tage im Voraus":
      "A care access begins at most {days} days ahead",
  "Server|Eine Betreuung dauert höchstens {days} Tage":
      "A care access lasts at most {days} days",
  "Server|Bitte angeben, bis wann die Betreuung geht":
      "Please say until when the care access lasts",
  "Server|Ungültige Auswahl für die Betreuung":
      "Invalid selection for the care access",
  "Server|Bitte mindestens ein Kind auswählen":
      "Please choose at least one child",
  "Server|Die Betreuung ist beendet.": "The care access has ended.",
  "Server|Mit einem Betreuungszugang nicht verfügbar":
      "Not available with a care access",
  "Server|Betreuung beendet": "Care access ended",
  "Server|Der Betreuungszugang von {name} ist abgelaufen. Das Konto wurde entfernt.":
      "{name}'s care access has run out. The account was removed.",
  "Server|Der Betreuungszugang von {name} wurde beendet. Das Konto wurde entfernt.":
      "{name}'s care access was ended. The account was removed.",
  "Server|Ein Betreuungszugang bleibt, wie er ist. Beende ihn und lade die Person neu ein.":
      "A care access stays as it is. End it and invite the person again.",
  "Server|Der Name ist zu lang (höchstens {count} Zeichen)":
      "The name is too long (at most {count} characters)",
  "Server|Nur Erwachsene können eine Betreuung einrichten":
      "Only adults can set up a care access",
  "Server|Der Beginn der Betreuung liegt zu weit zurück":
      "The care access cannot begin that far back",
  "Server|Die Sicherung stammt von einer neueren Famio-Version als dieser Server ({version}).":
      "The backup comes from a newer Famio version than this server ({version}).",
  "Server|In der Sicherung gibt es keinen Administrator.":
      "The backup contains no administrator.",
  "Server|{what}: Antwort {status}": "{what}: answer {status}",
  "Server|Abgleich": "Sync",
  "Server|Eine Datei aus der Sicherung ließ sich nicht öffnen.":
      "A file from the backup could not be opened.",
  "Server|Kein Eintrag der Sicherung ist lesbar.":
      "No entry in the backup can be read.",
  "Server|Der Probestart ist fehlgeschlagen ({error}).":
      "The trial start failed ({error}).",
  "Server|Die Probe läuft bereits": "The trial is already running",
  "Server|Die Probe der Wiederherstellung meldet: {problems}":
      "The trial restore reports: {problems}",
};

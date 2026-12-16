-- Daily Trivia: 8 questions a day from 16 Dec 2026 (was 5), and harder
-- multiple-choice options.
--
-- Question schedule: 15 Dec used positions 0-4; from 16 Dec each day takes the
-- next 8 positions (16 Dec = 5-12, 17 Dec = 13-20, ...), wrapping round the
-- bank. Dates before 16 Dec keep the old 5-a-day mapping so past attempts
-- still line up. submit_daily_trivia already scores against however many
-- questions the day has.
create or replace function public.daily_trivia_question_ids(p_date date)
returns uuid[]
language sql
stable
security definer
set search_path = ''
as $$
  with ranked as (
    select id,
           (row_number() over (order by position) - 1)::integer as rn,
           (count(*) over ())::integer as n
    from public.trivia_questions
  ),
  bounds as (
    select case when p_date < date '2026-12-16'
                then ((((p_date - date '2026-12-15') * 5) % n) + n) % n
                else (((5 + (p_date - date '2026-12-16') * 8) % n) + n) % n
           end as start,
           case when p_date < date '2026-12-16' then 5 else 8 end as per_day,
           n
    from ranked
    limit 1
  )
  select array_agg(r.id order by (r.rn - b.start + b.n) % b.n)
  from ranked r
  cross join bounds b
  where (r.rn - b.start + b.n) % b.n < b.per_day
$$;

-- Harder distractors for templated trivia questions (question text and
-- correct answers unchanged; positions 0-4, played on 15 Dec, untouched).
update public.trivia_questions set options = array['Cork', 'Galway', 'Tipperary', 'Antrim']::text[], correct_index = 1 where position = 5 and question = 'Who won the 1988 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Westmeath', 'Kildare', 'Laois', 'Dublin']::text[], correct_index = 3 where position = 7 and question = 'Which county is known as ''The Dubs''?';
update public.trivia_questions set options = array['Galway', 'Kerry', 'Mayo', 'Dublin']::text[], correct_index = 3 where position = 11 and question = 'Who won the 2019 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Galway', 'Tipperary', 'Limerick', 'Wexford']::text[], correct_index = 3 where position = 12 and question = 'Who did Cork beat in the 1977 All-Ireland hurling final?';
update public.trivia_questions set options = array['Galway', 'Kerry', 'Cork', 'Offaly']::text[], correct_index = 3 where position = 13 and question = 'Who won the 1971 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Kilkenny', 'Tipperary', 'Cork', 'Limerick']::text[], correct_index = 0 where position = 15 and question = 'Who won the 2014 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Kerry', 'Limerick', 'Clare', 'Cork']::text[], correct_index = 0 where position = 21 and question = 'In which county is Fitzgerald Stadium?';
update public.trivia_questions set options = array['Belfast', 'Letterkenny', 'Ballybofey', 'Clones']::text[], correct_index = 0 where position = 23 and question = 'Corrigan Park is in which town or city?';
update public.trivia_questions set options = array['Birr', 'Tullamore', 'Newbridge', 'Portlaoise']::text[], correct_index = 0 where position = 27 and question = 'St Brendan''s Park is in which town or city?';
update public.trivia_questions set options = array['Cork', 'Clare', 'Waterford', 'Kerry']::text[], correct_index = 2 where position = 38 and question = 'Which county is known as ''The Déise''?';
update public.trivia_questions set options = array['Roscommon', 'Galway', 'Mayo', 'Leitrim']::text[], correct_index = 0 where position = 39 and question = 'Which county is known as ''The Rossies''?';
update public.trivia_questions set options = array['Down', 'Cavan', 'Antrim', 'Tyrone']::text[], correct_index = 3 where position = 42 and question = 'Which county is known as ''The Red Hand County''?';
update public.trivia_questions set options = array['Newbridge', 'Navan', 'Portlaoise', 'Tullamore']::text[], correct_index = 2 where position = 45 and question = 'O''Moore Park is in which town or city?';
update public.trivia_questions set options = array['Galway', 'Sligo', 'Mayo', 'Leitrim']::text[], correct_index = 0 where position = 46 and question = 'In which county is Pearse Stadium?';
update public.trivia_questions set options = array['Westmeath', 'Laois', 'Louth', 'Wexford']::text[], correct_index = 1 where position = 47 and question = 'Which county is known as ''The O''Moore County''?';
update public.trivia_questions set options = array['Tralee', 'Dungarvan', 'Thurles', 'Killarney']::text[], correct_index = 2 where position = 49 and question = 'Semple Stadium is in which town or city?';
update public.trivia_questions set options = array['Dublin', 'Kerry', 'Offaly', 'Roscommon']::text[], correct_index = 1 where position = 52 and question = 'Who won the 1979 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Tyrone', 'Mayo', 'Kerry', 'Armagh']::text[], correct_index = 0 where position = 56 and question = 'Who won the 2008 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Kilkenny', 'Offaly', 'Galway', 'Cork']::text[], correct_index = 3 where position = 57 and question = 'Who won the 2004 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Kerry', 'Cork', 'Waterford', 'Clare']::text[], correct_index = 2 where position = 58 and question = 'In which county is Walsh Park?';
update public.trivia_questions set options = array['Limerick', 'Kerry', 'Clare', 'Tipperary']::text[], correct_index = 3 where position = 59 and question = 'In which county is Semple Stadium?';
update public.trivia_questions set options = array['Castlebar', 'Carrick-on-Shannon', 'Salthill', 'Tuam']::text[], correct_index = 1 where position = 61 and question = 'Páirc Seán Mac Diarmada is in which town or city?';
update public.trivia_questions set options = array['Cavan', 'Antrim', 'Derry', 'Down']::text[], correct_index = 1 where position = 62 and question = 'Which county is known as ''The Saffrons''?';
update public.trivia_questions set options = array['Clare', 'Cork', 'Waterford', 'Kilkenny']::text[], correct_index = 3 where position = 63 and question = 'Who won the 2008 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Dublin', 'Longford', 'Wicklow', 'Laois']::text[], correct_index = 0 where position = 64 and question = 'In which county is Croke Park?';
update public.trivia_questions set options = array['Kildare', 'Offaly', 'Louth', 'Laois']::text[], correct_index = 3 where position = 69 and question = 'In which county is O''Moore Park?';
update public.trivia_questions set options = array['Offaly', 'Limerick', 'Kilkenny', 'Galway']::text[], correct_index = 0 where position = 73 and question = 'Who won the 1994 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Donegal', 'Tyrone', 'Down', 'Kerry']::text[], correct_index = 3 where position = 74 and question = 'Who did Dublin beat in the 2011 All-Ireland football final?';
update public.trivia_questions set options = array['Mayo', 'Dublin', 'Kerry', 'Down']::text[], correct_index = 1 where position = 75 and question = 'Who won the 2016 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Enniskillen', 'Ballybofey', 'Clones', 'Newry']::text[], correct_index = 0 where position = 76 and question = 'Brewster Park is in which town or city?';
update public.trivia_questions set options = array['Ballybofey', 'Newry', 'Enniskillen', 'Clones']::text[], correct_index = 1 where position = 77 and question = 'Páirc Esler is in which town or city?';
update public.trivia_questions set options = array['Cork', 'Galway', 'Kilkenny', 'Antrim']::text[], correct_index = 2 where position = 88 and question = 'Who won the 1983 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Donegal', 'Derry', 'Dublin', 'Tyrone']::text[], correct_index = 2 where position = 93 and question = 'Who won the 1995 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Kilkenny', 'Wexford', 'Wicklow', 'Dublin']::text[], correct_index = 0 where position = 94 and question = 'Which county is known as ''The Cats''?';
update public.trivia_questions set options = array['Offaly', 'Limerick', 'Cork', 'Kilkenny']::text[], correct_index = 2 where position = 109 and question = 'Who won the 1999 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Donegal', 'Down', 'Antrim', 'Tyrone']::text[], correct_index = 0 where position = 118 and question = 'In which county is MacCumhaill Park?';
update public.trivia_questions set options = array['Salthill', 'Castlebar', 'Tuam', 'Carrick-on-Shannon']::text[], correct_index = 2 where position = 120 and question = 'Tuam Stadium is in which town or city?';
update public.trivia_questions set options = array['Meath', 'Cork', 'Tyrone', 'Offaly']::text[], correct_index = 0 where position = 122 and question = 'Who won the 1988 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Galway', 'Cork', 'Armagh', 'Dublin']::text[], correct_index = 3 where position = 126 and question = 'Who won the 1983 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Longford', 'Westmeath', 'Louth', 'Wexford']::text[], correct_index = 2 where position = 127 and question = 'Which county is known as ''The Wee County''?';
update public.trivia_questions set options = array['Offaly', 'Carlow', 'Meath', 'Dublin']::text[], correct_index = 2 where position = 128 and question = 'Which county is known as ''The Royal County''?';
update public.trivia_questions set options = array['Wexford', 'Kilkenny', 'Offaly', 'Clare']::text[], correct_index = 1 where position = 131 and question = 'Who won the 2000 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Galway', 'Wexford', 'Limerick', 'Cork']::text[], correct_index = 3 where position = 144 and question = 'Who won the 1976 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Offaly', 'Louth', 'Meath', 'Westmeath']::text[], correct_index = 2 where position = 145 and question = 'In which county is Páirc Tailteann?';
update public.trivia_questions set options = array['Westmeath', 'Longford', 'Dublin', 'Meath']::text[], correct_index = 1 where position = 146 and question = 'In which county is Pearse Park?';
update public.trivia_questions set options = array['Omagh', 'Letterkenny', 'Clones', 'Belfast']::text[], correct_index = 1 where position = 150 and question = 'O''Donnell Park is in which town or city?';
update public.trivia_questions set options = array['Kerry', 'Tyrone', 'Cork', 'Offaly']::text[], correct_index = 0 where position = 152 and question = 'Who won the 1986 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Kerry', 'Galway', 'Tyrone', 'Armagh']::text[], correct_index = 2 where position = 157 and question = 'Who did Dublin beat in the 2018 All-Ireland football final?';
update public.trivia_questions set options = array['Armagh', 'Fermanagh', 'Monaghan', 'Cavan']::text[], correct_index = 2 where position = 159 and question = 'In which county is St Tiernach''s Park?';
update public.trivia_questions set options = array['Down', 'Cavan', 'Fermanagh', 'Antrim']::text[], correct_index = 0 where position = 161 and question = 'Which county is known as ''The Mourne County''?';
update public.trivia_questions set options = array['Waterford', 'Cork', 'Clare', 'Limerick']::text[], correct_index = 0 where position = 162 and question = 'In which county is Fraher Field?';
update public.trivia_questions set options = array['Galway', 'Sligo', 'Leitrim', 'Roscommon']::text[], correct_index = 1 where position = 169 and question = 'In which county is Markievicz Park?';
update public.trivia_questions set options = array['Kerry', 'Meath', 'Mayo', 'Galway']::text[], correct_index = 1 where position = 171 and question = 'Who won the 1996 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Kerry', 'Meath', 'Cork', 'Armagh']::text[], correct_index = 1 where position = 174 and question = 'Who did Galway beat in the 2001 All-Ireland football final?';
update public.trivia_questions set options = array['Limerick', 'Cork', 'Kilkenny', 'Clare']::text[], correct_index = 3 where position = 175 and question = 'Who won the 2024 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Cork', 'Mayo', 'Kerry', 'Meath']::text[], correct_index = 0 where position = 176 and question = 'Who won the 1990 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Kerry', 'Dublin', 'Galway', 'Donegal']::text[], correct_index = 0 where position = 177 and question = 'Who won the 2022 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Cork', 'Tipperary', 'Kilkenny', 'Clare']::text[], correct_index = 1 where position = 181 and question = 'Who won the 2025 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Offaly', 'Kildare', 'Wexford', 'Dublin']::text[], correct_index = 2 where position = 182 and question = 'Which county is known as ''The Yellowbellies''?';
update public.trivia_questions set options = array['Derry', 'Monaghan', 'Armagh', 'Cavan']::text[], correct_index = 3 where position = 186 and question = 'In which county is Breffni Park?';
update public.trivia_questions set options = array['Tipperary', 'Galway', 'Clare', 'Cork']::text[], correct_index = 0 where position = 188 and question = 'Who won the 2001 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Antrim', 'Derry', 'Donegal', 'Tyrone']::text[], correct_index = 0 where position = 194 and question = 'In which county is Corrigan Park?';
update public.trivia_questions set options = array['Down', 'Derry', 'Tyrone', 'Armagh']::text[], correct_index = 2 where position = 195 and question = 'In which county is Healy Park?';
update public.trivia_questions set options = array['Dublin', 'Kerry', 'Down', 'Cork']::text[], correct_index = 3 where position = 198 and question = 'Who won the 2010 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Kerry', 'Cork', 'Tyrone', 'Dublin']::text[], correct_index = 2 where position = 199 and question = 'Who won the 2005 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Dublin', 'Donegal', 'Mayo', 'Kerry']::text[], correct_index = 0 where position = 203 and question = 'Who won the 2015 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Carrick-on-Shannon', 'Tuam', 'Castlebar', 'Salthill']::text[], correct_index = 3 where position = 207 and question = 'Pearse Stadium is in which town or city?';
update public.trivia_questions set options = array['Sligo', 'Mayo', 'Roscommon', 'Leitrim']::text[], correct_index = 0 where position = 214 and question = 'Which county is known as ''The Yeats County''?';
update public.trivia_questions set options = array['Dublin', 'Meath', 'Kerry', 'Armagh']::text[], correct_index = 0 where position = 216 and question = 'Who won the 1976 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Galway', 'Clare', 'Tipperary', 'Kilkenny']::text[], correct_index = 3 where position = 217 and question = 'Who won the 2012 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Letterkenny', 'Omagh', 'Enniskillen', 'Ballybofey']::text[], correct_index = 1 where position = 222 and question = 'Healy Park is in which town or city?';
update public.trivia_questions set options = array['Cork', 'Offaly', 'Tipperary', 'Kilkenny']::text[], correct_index = 1 where position = 223 and question = 'Who won the 1998 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Armagh', 'Dublin', 'Kerry', 'Galway']::text[], correct_index = 1 where position = 224 and question = 'Who won the 1974 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Armagh', 'Cavan', 'Fermanagh', 'Monaghan']::text[], correct_index = 0 where position = 225 and question = 'Which county is known as ''The Orchard County''?';
update public.trivia_questions set options = array['Cork', 'Clare', 'Waterford', 'Kerry']::text[], correct_index = 3 where position = 229 and question = 'Which county is known as ''The Kingdom''?';
update public.trivia_questions set options = array['Limerick', 'Clare', 'Cork', 'Kerry']::text[], correct_index = 2 where position = 231 and question = 'In which county is Páirc Uí Chaoimh?';
update public.trivia_questions set options = array['Cavan', 'Monaghan', 'Derry', 'Down']::text[], correct_index = 2 where position = 234 and question = 'In which county is Celtic Park?';
update public.trivia_questions set options = array['Kildare', 'Kerry', 'Galway', 'Tyrone']::text[], correct_index = 1 where position = 237 and question = 'Who did Armagh beat in the 2002 All-Ireland football final?';
update public.trivia_questions set options = array['Birr', 'Navan', 'Portlaoise', 'Newbridge']::text[], correct_index = 3 where position = 240 and question = 'St Conleth''s Park is in which town or city?';
update public.trivia_questions set options = array['Galway', 'Mayo', 'Sligo', 'Leitrim']::text[], correct_index = 0 where position = 241 and question = 'In which county is Tuam Stadium?';
update public.trivia_questions set options = array['Kilkenny', 'Limerick', 'Galway', 'Wexford']::text[], correct_index = 2 where position = 242 and question = 'Who did Offaly beat in the 1981 All-Ireland hurling final?';
update public.trivia_questions set options = array['Cork', 'Tyrone', 'Mayo', 'Donegal']::text[], correct_index = 2 where position = 248 and question = 'Who did Dublin beat in the 2013 All-Ireland football final?';
update public.trivia_questions set options = array['Thurles', 'Dungarvan', 'Tralee', 'Killarney']::text[], correct_index = 3 where position = 249 and question = 'Fitzgerald Stadium is in which town or city?';
update public.trivia_questions set options = array['Galway', 'Kilkenny', 'Cork', 'Limerick']::text[], correct_index = 1 where position = 255 and question = 'Who won the 1972 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Kerry', 'Donegal', 'Dublin', 'Mayo']::text[], correct_index = 0 where position = 260 and question = 'Who won the 2025 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Down', 'Kerry', 'Derry', 'Dublin']::text[], correct_index = 3 where position = 264 and question = 'Who did Donegal beat in the 1992 All-Ireland football final?';
update public.trivia_questions set options = array['Limerick', 'Tipperary', 'Waterford', 'Clare']::text[], correct_index = 3 where position = 265 and question = 'Which county is known as ''The Banner County''?';
update public.trivia_questions set options = array['Dublin', 'Down', 'Donegal', 'Kerry']::text[], correct_index = 3 where position = 268 and question = 'Who won the 2014 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Cork', 'Kilkenny', 'Tipperary', 'Limerick']::text[], correct_index = 1 where position = 270 and question = 'Who won the 1992 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Galway', 'Meath', 'Cork', 'Kerry']::text[], correct_index = 3 where position = 274 and question = 'Who won the 1970 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Kerry', 'Limerick', 'Cork', 'Waterford']::text[], correct_index = 2 where position = 277 and question = 'In which county is Páirc Uí Rinn?';
update public.trivia_questions set options = array['Navan', 'Portlaoise', 'Birr', 'Tullamore']::text[], correct_index = 0 where position = 279 and question = 'Páirc Tailteann is in which town or city?';
update public.trivia_questions set options = array['Dublin', 'Offaly', 'Armagh', 'Galway']::text[], correct_index = 0 where position = 286 and question = 'Who won the 1977 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Kildare', 'Tyrone', 'Dublin', 'Mayo']::text[], correct_index = 3 where position = 287 and question = 'Who did Kerry beat in the 1997 All-Ireland football final?';
update public.trivia_questions set options = array['Kilkenny', 'Limerick', 'Tipperary', 'Wexford']::text[], correct_index = 0 where position = 288 and question = 'Who won the 1974 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Waterford', 'Galway', 'Clare', 'Cork']::text[], correct_index = 2 where position = 289 and question = 'Who won the 2013 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Louth', 'Westmeath', 'Kilkenny', 'Offaly']::text[], correct_index = 1 where position = 290 and question = 'Which county is known as ''The Lake County''?';
update public.trivia_questions set options = array['Galway', 'Kilkenny', 'Cork', 'Tipperary']::text[], correct_index = 3 where position = 293 and question = 'Who won the 2019 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Monaghan', 'Donegal', 'Down', 'Antrim']::text[], correct_index = 1 where position = 296 and question = 'In which county is O''Donnell Park?';
update public.trivia_questions set options = array['Galway', 'Dublin', 'Kildare', 'Donegal']::text[], correct_index = 0 where position = 299 and question = 'Who won the 1998 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Kerry', 'Meath', 'Tyrone', 'Dublin']::text[], correct_index = 1 where position = 301 and question = 'Who did Down beat in the 1991 All-Ireland football final?';
update public.trivia_questions set options = array['Carrick-on-Shannon', 'Castlebar', 'Tuam', 'Salthill']::text[], correct_index = 1 where position = 302 and question = 'MacHale Park is in which town or city?';
update public.trivia_questions set options = array['Derry', 'Dublin', 'Cork', 'Galway']::text[], correct_index = 2 where position = 304 and question = 'Who did Meath beat in the 1987 All-Ireland football final?';
update public.trivia_questions set options = array['Down', 'Armagh', 'Tyrone', 'Mayo']::text[], correct_index = 3 where position = 307 and question = 'Who did Kerry beat in the 2004 All-Ireland football final?';
update public.trivia_questions set options = array['Tyrone', 'Antrim', 'Monaghan', 'Armagh']::text[], correct_index = 1 where position = 311 and question = 'In which county is Casement Park?';
update public.trivia_questions set options = array['Cork', 'Dublin', 'Mayo', 'Donegal']::text[], correct_index = 0 where position = 313 and question = 'Who won the 1989 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Carlow', 'Meath', 'Wexford', 'Wicklow']::text[], correct_index = 2 where position = 316 and question = 'Which county is known as ''The Model County''?';
update public.trivia_questions set options = array['Thurles', 'Killarney', 'Tralee', 'Dungarvan']::text[], correct_index = 3 where position = 317 and question = 'Fraher Field is in which town or city?';
update public.trivia_questions set options = array['Meath', 'Cork', 'Kerry', 'Offaly']::text[], correct_index = 3 where position = 318 and question = 'Who won the 1982 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Donegal', 'Down', 'Fermanagh', 'Cavan']::text[], correct_index = 3 where position = 323 and question = 'Which county is known as ''The Breffni County''?';
update public.trivia_questions set options = array['Donegal', 'Cavan', 'Armagh', 'Fermanagh']::text[], correct_index = 3 where position = 325 and question = 'Which county is known as ''The Erne County''?';
update public.trivia_questions set options = array['Monaghan', 'Donegal', 'Fermanagh', 'Derry']::text[], correct_index = 3 where position = 330 and question = 'Which county is known as ''The Oak Leaf County''?';
update public.trivia_questions set options = array['Westmeath', 'Longford', 'Offaly', 'Carlow']::text[], correct_index = 3 where position = 336 and question = 'In which county is Cullen Park?';
update public.trivia_questions set options = array['Waterford', 'Clare', 'Cork', 'Limerick']::text[], correct_index = 2 where position = 337 and question = 'Which county is known as ''The Rebel County''?';
update public.trivia_questions set options = array['Donegal', 'Down', 'Armagh', 'Derry']::text[], correct_index = 3 where position = 343 and question = 'In which county is Owenbeg?';
update public.trivia_questions set options = array['Dublin', 'Galway', 'Armagh', 'Cork']::text[], correct_index = 0 where position = 344 and question = 'Who did Kerry beat in the 1975 All-Ireland football final?';
update public.trivia_questions set options = array['Clare', 'Tipperary', 'Cork', 'Galway']::text[], correct_index = 1 where position = 346 and question = 'Who did Kilkenny beat in the 2011 All-Ireland hurling final?';
update public.trivia_questions set options = array['Galway', 'Wexford', 'Kilkenny', 'Tipperary']::text[], correct_index = 2 where position = 348 and question = 'Who won the 1975 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Galway', 'Cork', 'Kilkenny', 'Waterford']::text[], correct_index = 2 where position = 350 and question = 'Who did Tipperary beat in the 2010 All-Ireland hurling final?';
update public.trivia_questions set options = array['Sligo', 'Leitrim', 'Mayo', 'Roscommon']::text[], correct_index = 1 where position = 356 and question = 'In which county is Páirc Seán Mac Diarmada?';
update public.trivia_questions set options = array['Tipperary', 'Limerick', 'Kerry', 'Waterford']::text[], correct_index = 0 where position = 357 and question = 'Which county is known as ''The Premier County''?';
update public.trivia_questions set options = array['Roscommon', 'Sligo', 'Mayo', 'Leitrim']::text[], correct_index = 2 where position = 359 and question = 'In which county is MacHale Park?';
update public.trivia_questions set options = array['Tipperary', 'Cork', 'Offaly', 'Limerick']::text[], correct_index = 0 where position = 360 and question = 'Who did Clare beat in the 1997 All-Ireland hurling final?';
update public.trivia_questions set options = array['Dublin', 'Donegal', 'Down', 'Kerry']::text[], correct_index = 2 where position = 371 and question = 'Who won the 1994 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Waterford', 'Clare', 'Cork', 'Kilkenny']::text[], correct_index = 2 where position = 374 and question = 'Who did Limerick beat in the 2021 All-Ireland hurling final?';
update public.trivia_questions set options = array['Dublin', 'Galway', 'Mayo', 'Kerry']::text[], correct_index = 0 where position = 375 and question = 'Who won the 2017 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Armagh', 'Derry', 'Down', 'Cavan']::text[], correct_index = 2 where position = 376 and question = 'In which county is Páirc Esler?';
update public.trivia_questions set options = array['Dublin', 'Longford', 'Wexford', 'Westmeath']::text[], correct_index = 2 where position = 378 and question = 'In which county is Wexford Park?';
update public.trivia_questions set options = array['Tullamore', 'Navan', 'Newbridge', 'Portlaoise']::text[], correct_index = 0 where position = 384 and question = 'O''Connor Park is in which town or city?';
update public.trivia_questions set options = array['Galway', 'Waterford', 'Kilkenny', 'Limerick']::text[], correct_index = 3 where position = 386 and question = 'Who won the 2023 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Galway', 'Offaly', 'Kilkenny', 'Limerick']::text[], correct_index = 1 where position = 389 and question = 'Who did Cork beat in the 1984 All-Ireland hurling final?';
update public.trivia_questions set options = array['Killarney', 'Tralee', 'Dungarvan', 'Thurles']::text[], correct_index = 1 where position = 390 and question = 'Austin Stack Park is in which town or city?';
update public.trivia_questions set options = array['Offaly', 'Dublin', 'Laois', 'Carlow']::text[], correct_index = 3 where position = 394 and question = 'Which county is known as ''The Dolmen County''?';
update public.trivia_questions set options = array['Offaly', 'Limerick', 'Wexford', 'Galway']::text[], correct_index = 3 where position = 396 and question = 'Who won the 1980 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Clones', 'Belfast', 'Newry', 'Enniskillen']::text[], correct_index = 1 where position = 397 and question = 'Casement Park is in which town or city?';
update public.trivia_questions set options = array['Offaly', 'Cork', 'Kilkenny', 'Tipperary']::text[], correct_index = 2 where position = 399 and question = 'Who won the 2006 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Limerick', 'Cork', 'Kerry', 'Clare']::text[], correct_index = 0 where position = 403 and question = 'Which county is known as ''The Treaty County''?';
update public.trivia_questions set options = array['Kerry', 'Tyrone', 'Armagh', 'Galway']::text[], correct_index = 2 where position = 404 and question = 'Who won the 2024 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Laois', 'Kildare', 'Carlow', 'Offaly']::text[], correct_index = 1 where position = 407 and question = 'Which county is known as ''The Lilywhites''?';
update public.trivia_questions set options = array['Galway', 'Kilkenny', 'Limerick', 'Wexford']::text[], correct_index = 3 where position = 410 and question = 'Who won the 1996 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Kerry', 'Tipperary', 'Cork', 'Limerick']::text[], correct_index = 3 where position = 412 and question = 'In which county is the Gaelic Grounds?';
update public.trivia_questions set options = array['Wicklow', 'Kildare', 'Kilkenny', 'Longford']::text[], correct_index = 0 where position = 419 and question = 'Which county is known as ''The Garden County''?';
update public.trivia_questions set options = array['Dublin', 'Kildare', 'Longford', 'Laois']::text[], correct_index = 1 where position = 420 and question = 'In which county is St Conleth''s Park?';
update public.trivia_questions set options = array['Waterford', 'Kilkenny', 'Cork', 'Limerick']::text[], correct_index = 3 where position = 424 and question = 'Who won the 2022 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Armagh', 'Galway', 'Donegal', 'Mayo']::text[], correct_index = 3 where position = 427 and question = 'Who did Dublin beat in the 2020 All-Ireland football final?';
update public.trivia_questions set options = array['Laois', 'Kilkenny', 'Meath', 'Offaly']::text[], correct_index = 3 where position = 432 and question = 'In which county is O''Connor Park?';
update public.trivia_questions set options = array['Offaly', 'Carlow', 'Louth', 'Laois']::text[], correct_index = 0 where position = 433 and question = 'Which county is known as ''The Faithful County''?';
update public.trivia_questions set options = array['Dublin', 'Armagh', 'Kerry', 'Tyrone']::text[], correct_index = 0 where position = 438 and question = 'Who won the 2023 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Tyrone', 'Dublin', 'Galway', 'Kerry']::text[], correct_index = 3 where position = 442 and question = 'Who won the 1984 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Tyrone', 'Derry', 'Fermanagh', 'Armagh']::text[], correct_index = 3 where position = 443 and question = 'In which county is the Athletic Grounds?';
update public.trivia_questions set options = array['Laois', 'Westmeath', 'Kildare', 'Wicklow']::text[], correct_index = 2 where position = 445 and question = 'Which county is known as ''The Short Grass County''?';
update public.trivia_questions set options = array['Armagh', 'Meath', 'Kerry', 'Mayo']::text[], correct_index = 2 where position = 448 and question = 'Who won the 2006 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Mayo', 'Galway', 'Roscommon', 'Sligo']::text[], correct_index = 0 where position = 449 and question = 'Which county is known as ''The Heather County''?';
update public.trivia_questions set options = array['Cork', 'Limerick', 'Waterford', 'Kerry']::text[], correct_index = 3 where position = 450 and question = 'In which county is Austin Stack Park?';
update public.trivia_questions set options = array['Tyrone', 'Down', 'Derry', 'Donegal']::text[], correct_index = 3 where position = 451 and question = 'Which county is known as ''Tír Chonaill''?';
update public.trivia_questions set options = array['Offaly', 'Louth', 'Westmeath', 'Longford']::text[], correct_index = 0 where position = 457 and question = 'In which county is St Brendan''s Park?';
update public.trivia_questions set options = array['Ballybofey', 'Belfast', 'Letterkenny', 'Omagh']::text[], correct_index = 0 where position = 461 and question = 'MacCumhaill Park is in which town or city?';
update public.trivia_questions set options = array['Galway', 'Cork', 'Mayo', 'Tyrone']::text[], correct_index = 1 where position = 462 and question = 'Who did Kerry beat in the 2007 All-Ireland football final?';
update public.trivia_questions set options = array['Fermanagh', 'Tyrone', 'Derry', 'Antrim']::text[], correct_index = 0 where position = 466 and question = 'In which county is Brewster Park?';
update public.trivia_questions set options = array['Cork', 'Armagh', 'Meath', 'Galway']::text[], correct_index = 0 where position = 471 and question = 'Who won the 1973 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Wicklow', 'Kildare', 'Carlow', 'Louth']::text[], correct_index = 0 where position = 472 and question = 'In which county is Aughrim County Ground?';
update public.trivia_questions set options = array['Leitrim', 'Roscommon', 'Galway', 'Mayo']::text[], correct_index = 1 where position = 474 and question = 'In which county is Dr Hyde Park?';
update public.trivia_questions set options = array['Monaghan', 'Antrim', 'Fermanagh', 'Donegal']::text[], correct_index = 0 where position = 476 and question = 'Which county is known as ''The Farney County''?';
update public.trivia_questions set options = array['Wexford', 'Dublin', 'Kilkenny', 'Louth']::text[], correct_index = 1 where position = 481 and question = 'In which county is Parnell Park?';
update public.trivia_questions set options = array['Laois', 'Kilkenny', 'Meath', 'Westmeath']::text[], correct_index = 1 where position = 486 and question = 'In which county is Nowlan Park?';
update public.trivia_questions set options = array['Roscommon', 'Leitrim', 'Sligo', 'Galway']::text[], correct_index = 3 where position = 489 and question = 'Which county is known as ''The Tribesmen''?';
update public.trivia_questions set options = array['Offaly', 'Galway', 'Clare', 'Cork']::text[], correct_index = 3 where position = 491 and question = 'Who won the 1990 All-Ireland Senior Hurling Championship?';
update public.trivia_questions set options = array['Dublin', 'Cork', 'Kerry', 'Down']::text[], correct_index = 2 where position = 494 and question = 'Who won the 2009 All-Ireland Senior Football Championship?';
update public.trivia_questions set options = array['Belfast', 'Letterkenny', 'Clones', 'Newry']::text[], correct_index = 2 where position = 495 and question = 'St Tiernach''s Park is in which town or city?';
update public.trivia_questions set options = array['Wexford', 'Limerick', 'Kilkenny', 'Tipperary']::text[], correct_index = 1 where position = 498 and question = 'Who won the 1973 All-Ireland Senior Hurling Championship?';

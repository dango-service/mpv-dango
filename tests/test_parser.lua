local root = assert(arg[1], "plugin directory argument required")
package.path = root .. "/?.lua;" .. package.path

local Parser = require("dango_parser")

local count = 0
local function check(cond, msg)
    if not cond then
        error(msg or "assertion failed", 2)
    end
end

local function test(name, fn)
    local ok, err = pcall(fn)
    if not ok then
        error("FAIL " .. name .. ": " .. tostring(err), 0)
    end
    count = count + 1
    print("PASS " .. name)
end

test("anime fansub dash numbering", function()
    local res = Parser.parse_media("/Anime/Dandadan/[SubsPlease] Dandadan - 07 (1080p) [A1B2C3D4].mkv", nil, 1440)
    check(res.title == "Dandadan", "expected Dandadan, got " .. tostring(res.title))
    check(res.media_type == "anime", "expected anime, got " .. tostring(res.media_type))
    check(res.season == 1, "expected season 1, got " .. tostring(res.season))
    check(res.episode == 7, "expected episode 7, got " .. tostring(res.episode))
end)

test("tv scene SxxExx dot separated", function()
    local res = Parser.parse_media("/Series/Severance/Severance.S02E03.2160p.WEB-DL.H.265.mkv", nil, 3000)
    check(res.title == "Severance", "expected Severance, got " .. tostring(res.title))
    check(res.media_type == "show", "expected show, got " .. tostring(res.media_type))
    check(res.season == 2, "expected season 2, got " .. tostring(res.season))
    check(res.episode == 3, "expected episode 3, got " .. tostring(res.episode))
end)

test("bare episode number inside Season 2 folder", function()
    local res = Parser.parse_media("/Anime/Frieren/Season 2/05.mkv", nil, 1420)
    check(res.title == "Frieren", "expected Frieren, got " .. tostring(res.title))
    check(res.media_type == "anime", "expected anime, got " .. tostring(res.media_type))
    check(res.season == 2, "expected season 2, got " .. tostring(res.season))
    check(res.episode == 5, "expected episode 5, got " .. tostring(res.episode))
end)

test("anime title with season suffix", function()
    local res = Parser.parse_media("/Videos/[EMBER] Jujutsu Kaisen 2nd Season - 12 [1080p].mkv", nil, 1420)
    check(res.title == "Jujutsu Kaisen", "expected Jujutsu Kaisen, got " .. tostring(res.title))
    check(res.season == 2, "expected season 2, got " .. tostring(res.season))
    check(res.episode == 12, "expected episode 12, got " .. tostring(res.episode))
end)

test("title with dots and spaces preserved", function()
    local res = Parser.parse_media("/Anime/[Group] Dr. Stone - 04 [1080p].mkv", nil, 1420)
    check(res.title == "Dr. Stone", "expected Dr. Stone, got " .. tostring(res.title))
    check(res.episode == 4, "expected episode 4")
end)

test("movie with year", function()
    local res = Parser.parse_media("/Movies/Dune.Part.Two.2024.2160p.BluRay.mkv", nil, 9900)
    check(res.media_type == "movie", "expected movie, got " .. tostring(res.media_type))
    check(res.episode == nil, "expected nil episode")
    check(res.title == "Dune Part Two 2024" or res.title == "Dune Part Two", "got " .. tostring(res.title))
end)

test("movie with parenthesized year", function()
    local res = Parser.parse_media("/Movies/Spirited Away (2001) [1080p].mkv", nil, 7500)
    check(res.media_type == "movie", "expected movie")
    check(res.title == "Spirited Away", "expected Spirited Away, got " .. tostring(res.title))
    check(res.year == 2001, "expected 2001, got " .. tostring(res.year))
end)

test("fractional episode flagged", function()
    local res = Parser.parse_media("/Anime/[Group] ReZero - 05.5 [1080p].mkv", nil, 1400)
    check(res.fractional_episode == true, "expected fractional_episode=true")
end)

test("extract inline catalog IDs with word boundaries", function()
    local ids = Parser.extract_ids_from_text("/Anime/Dandadan [anilist_id=171018] {tvdb-424536} (tt1234567)/ep01.mkv")
    check(ids.anilist_id == 171018, "expected anilist_id=171018")
    check(ids.tvdb_id == 424536, "expected tvdb_id=424536")
    check(ids.imdb_id == "tt1234567", "expected imdb_id=tt1234567")

    local false_al = Parser.extract_ids_from_text("/Anime/mal_id=108187/01.mkv")
    check(false_al.mal_id == 108187, "expected mal_id=108187")
    check(false_al.anilist_id == nil, "must not misread mal_id as al_id")
end)

test("ignore extras and short clips without false positive on One Piece", function()
    local ign1 = Parser.is_extra_or_ignored("[Group] Dandadan - NCOP01 [1080p].mkv", "/Anime/Dandadan/NCOP01.mkv", 90, 180)
    check(ign1 == true, "expected NCOP ignored")

    local ign2 = Parser.is_extra_or_ignored("One Piece - 1080 [1080p].mkv", "/Anime/One Piece/One Piece - 1080 [1080p].mkv", 1420, 180)
    check(ign2 == false, "must not ignore One Piece")
end)

test("ignore stream URLs", function()
    check(Parser.is_stream_path("https://www.youtube.com/watch?v=123") == true)
    check(Parser.is_stream_path("ytdl://abc") == true)
    check(Parser.is_stream_path("/home/user/Videos/ep01.mkv") == false)
end)

test("LST.gg full disc, remux, encode, WEB-DL, WEBRip movies", function()
    local cases = {
        {
            "/Movies/The Lord of the Rings: The Fellowship of the Ring 2001 Extended 2160p USA UHD Blu-ray DV HDR HEVC TrueHD 7.1 Atmos-BeyondHD.mkv",
            "The Lord of the Rings: The Fellowship of the Ring",
            2001,
        },
        {
            "/Movies/Monsters, Inc. 2001 1080p CEE Blu-ray AVC DTS-HD MA 5.1.mkv",
            "Monsters, Inc.",
            2001,
        },
        {
            "/Movies/Clueless 1995 USA NTSC DVD DD 5.1.mkv",
            "Clueless",
            1995,
        },
        {
            "/Movies/The Lord of the Rings: The Two Towers 2002 2160p UHD BluRay REMUX DV HDR HEVC TrueHD 7.1 Atmos-FraMeSToR.mkv",
            "The Lord of the Rings: The Two Towers",
            2002,
        },
        {
            "/Movies/The Substance 2024 1080p UHD BluRay DD+ 5.1 DV HDR x265-coffee.mkv",
            "The Substance",
            2024,
        },
        {
            "/Movies/Transformers 2007 DVDRip DD 5.1 x264-NOGROUP.mkv",
            "Transformers",
            2007,
        },
        {
            "/Movies/Pumpkinhead: Blood Feud 2007 1080p ROKU WEB-DL AAC 2.0 H.264-SQS.mkv",
            "Pumpkinhead: Blood Feud",
            2007,
        },
        {
            "/Movies/Intuition AKA La Corazonada 2020 1080p NF WEBRip Dual-Audio DD+ 5.1 x264-CM.mkv",
            "Intuition",
            2020,
        },
        {
            "/Descargas/Dune.2021.1080p.BluRay.DDP.5.1.H.265-iVy.mkv",
            "Dune",
            2021,
        },
        {
            "/Movies/2001: A Space Odyssey 1968 2160p UHD BluRay.mkv",
            "2001: A Space Odyssey",
            1968,
        },
        {
            "/Movies/Blade Runner 2049 2017 2160p UHD BluRay.mkv",
            "Blade Runner 2049",
            2017,
        },
    }
    for _, c in ipairs(cases) do
        local res = Parser.parse_media(c[1], nil, 6500)
        check(res.media_type == "movie", "expected movie for " .. c[1] .. ", got " .. tostring(res.media_type))
        check(res.title == c[2], "expected title '" .. c[2] .. "', got '" .. tostring(res.title) .. "'")
        check(res.year == c[3], "expected year " .. tostring(c[3]) .. ", got " .. tostring(res.year))
    end
end)

test("LST.gg TV shows, double episodes, and year stripping", function()
    local res1 = Parser.parse_media("/TV/The Agency 2024 S01E10 2160p PMTP WEB-DL DD+ 5.1 DV HDR10+ H.265-NTb.mkv", nil, 3000)
    check(res1.title == "The Agency", "expected The Agency, got " .. tostring(res1.title))
    check(res1.year == 2024, "expected year 2024, got " .. tostring(res1.year))
    check(res1.media_type == "show", "expected show")
    check(res1.season == 1 and res1.episode == 10, "expected S01E10")

    local res2 = Parser.parse_media("/TV/Show.S01E01E02.1080p.WEB-DL.H.264-GRP.mkv", nil, 3600)
    check(res2.title == "Show" and res2.season == 1 and res2.episode == 2, "expected double episode S01E02")

    local res3 = Parser.parse_media("/TV/Show.S02E03-04.1080p.NF.WEB-DL.mkv", nil, 3600)
    check(res3.title == "Show" and res3.season == 2 and res3.episode == 4, "expected multi-episode S02E04")

    local res4 = Parser.parse_media("/TV/Show S00E01 Pilot Special 1080p.mkv", nil, 1500)
    check(res4.title == "Show" and res4.season == 0 and res4.episode == 1, "expected special S00E01")
end)

test("SeaDex, TRaSH, and GapMoe/denisplay anime formats", function()
    local r1 = Parser.parse_media(
        "/Descargas/The.Eminence.in.Shadow.2022.S01.1080p.BluRay.Dual-Audio.DD+.2.0.AV1-GapMoe/The.Eminence.in.Shadow.2022.S01E01.1080p.BluRay.Dual-Audio.DD+.2.0.AV1-GapMoe.mkv",
        nil,
        1420
    )
    check(r1.title == "The Eminence in Shadow", "expected The Eminence in Shadow, got " .. tostring(r1.title))
    check(r1.year == 2022, "expected year 2022")
    check(r1.media_type == "anime", "expected anime via Dual-Audio, got " .. tostring(r1.media_type))
    check(r1.season == 1 and r1.episode == 1, "expected S01E01")

    local r2 = Parser.parse_media(
        "/Descargas/[denisplay] Aharen Is Indecipherable (Season 1) [1080] [AV1]/[denisplay] Aharen Is Indecipherable - S01E04 (1080p) [AV1].mkv",
        nil,
        1420
    )
    check(r2.title == "Aharen Is Indecipherable", "expected Aharen Is Indecipherable, got " .. tostring(r2.title))
    check(r2.media_type == "anime", "expected anime")
    check(r2.season == 1 and r2.episode == 4, "expected S01E04")

    local r3 = Parser.parse_media(
        "/Videos/[Judas] Vinland Saga (Season 2) - 01 [1080p][HEVC x265 10bit][Dual-Audio][Multi-Subs].mkv",
        nil,
        1420
    )
    check(r3.title == "Vinland Saga", "expected Vinland Saga, got " .. tostring(r3.title))
    check(r3.season == 2 and r3.episode == 1, "expected S02E01, got S" .. tostring(r3.season) .. "E" .. tostring(r3.episode))
    check(r3.media_type == "anime", "expected anime")

    local r4 = Parser.parse_media(
        "/Anime/Frieren Beyond Journey's End/Frieren Beyond Journey's End (2023) - S01E05v2 - Phantoms of the Dead [Bluray-1080p][10bit][x265][Opus 2.0]-Group.mkv",
        nil,
        1440
    )
    check(r4.title == "Frieren Beyond Journey's End", "expected Frieren Beyond Journey's End, got " .. tostring(r4.title))
    check(r4.year == 2023 and r4.season == 1 and r4.episode == 5, "expected 2023 S01E05")
end)

test("protects movie sequel numbers and ignores SxxOP/SxxED/extras", function()
    local m1 = Parser.parse_media("/Movies/Big Hero 6 1080p BluRay.mkv", nil, 6120)
    check(m1.media_type == "movie" and m1.title == "Big Hero 6", "must not split Big Hero 6 into ep 6")

    local m2 = Parser.parse_media("/Movies/Toy Story 3 (2010) 1080p BluRay.mkv", nil, 6180)
    check(m2.media_type == "movie" and m2.title == "Toy Story 3" and m2.year == 2010)

    local ex1 = Parser.is_extra_or_ignored("S01ED01-Kyori-kan [Hakoniwa Lily].mkv", "/Anime/S01ED01-Kyori-kan [Hakoniwa Lily].mkv", 0, 180)
    check(ex1 == true, "expected S01ED01 ignored even if duration unknown")

    local ex2 = Parser.is_extra_or_ignored("S01OP-Hanarenai Kyori [TrySail].mkv", "/Anime/S01OP-Hanarenai Kyori [TrySail].mkv", 0, 180)
    check(ex2 == true, "expected S01OP ignored even if duration unknown")

    local jf_ids = Parser.extract_ids_from_text("/Movies/Dune (2021) [tmdbid-438631] [imdbid-tt1160419]/Dune.mkv")
    check(jf_ids.tmdb_id == 438631 and jf_ids.imdb_id == "tt1160419", "expected Jellyfin tmdbid/imdbid tags")
end)

test("classifies anime movies and standalone OVAs with video_format", function()
    local m1 = Parser.parse_media("/Anime/Look Back (2024) [1080p].mkv", nil, 3500)
    check(m1.media_type == "anime" and m1.video_format == "movie" and m1.episode == nil and m1.year == 2024, "expected anime movie in /Anime/")

    local m2 = Parser.parse_media("/Descargas/[SubsPlease] Look Back (2024) [1080p].mkv", nil, 3500)
    check(m2.media_type == "anime" and m2.video_format == "movie", "expected anime movie via fansub tag")

    local m3 = Parser.parse_media("/Movies/Spirited Away (2001) [anilist=199].mkv", nil, 7500)
    check(m3.media_type == "anime" and m3.video_format == "movie" and m3.identifiers.anilist_id == 199, "expected anime movie via anilist id")

    local ova = Parser.parse_media("/Anime/[Group] Standalone OVA (2024) [1080p].mkv", nil, 1500)
    check(ova.media_type == "anime" and ova.video_format == "movie", "expected standalone anime OVA with video_format=movie")

    local ep = Parser.parse_media("/Anime/[Group] Show - 01 [1080p].mkv", nil, 1420)
    check(ep.media_type == "anime" and ep.video_format == "series" and ep.episode == 1, "expected anime series episode")

    check(Parser.resolve_video_format("anime", nil, "movie", nil) == "movie")
    check(Parser.resolve_video_format("anime", "series", "movie", nil) == "series")
    check(Parser.resolve_video_format("show", nil, "movie", nil) == "series")
    check(Parser.resolve_video_format("movie", nil, nil, nil) == "movie")
end)

print(string.format("All %d parser tests passed.", count))

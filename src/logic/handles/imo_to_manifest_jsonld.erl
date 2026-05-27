%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Converter: #imo_record{} -> Schema.org JSON-LD manifest.
%%%
%%% Produces a Schema.org Dataset map for embedding in HTML as
%%% {@lt;script type="application/ld+json"}. 
%%% @context always includes schema.org (default vocab), dcterms, prov and dcat prefixes.
%%% @end
%%%-------------------------------------------------------------------
-module(imo_to_manifest_jsonld).
-author("Adam Bista").

-include("metadata/imo.hrl").

%% Bump when the IMO record shape, any parser, enrichment logic, or this
%% converter changes, to invalidate cached manifests in od_handle.
-define(MANIFEST_JSONLD_VERSION, 1).

-export([convert/4, version/0]).

%%--------------------------------------------------------------------
%% @doc
%% Returns the current manifest JSON-LD pipeline version.
%% Used by the caching layer to detect stale entries.
%% @end
%%--------------------------------------------------------------------
-spec version() -> pos_integer().
version() -> ?MANIFEST_JSONLD_VERSION.

%%--------------------------------------------------------------------
%% @doc
%% Converts an #imo_record{} into a Schema.org JSON-LD map.
%%
%% LandingPageUrl           - canonical share landing page URL.
%% PublicHandle             - persistent identifier  or undefined.
%% ContentManifestJsonLdUrl - URL for the subjectOf content-manifest link.
%% @end
%%--------------------------------------------------------------------
-spec convert(#imo_record{}, binary(), undefined | binary(), binary()) -> map().
convert(#imo_record{} = Imo, LandingPageUrl, PublicHandle, ContentManifestJsonLdUrl) ->
    ZoneName = oz_worker:get_name(),
    ZoneUrl  = oz_worker:get_url(),
    Base = #{
        <<"@context">> => build_context(Imo)
    },
    Funs = [
        fun(I, M) -> add_id(I, M, LandingPageUrl, PublicHandle) end,
        fun(I, M) -> add_url(I, M, LandingPageUrl) end,
        fun add_name/2,
        fun add_alternate_name/2,
        fun add_description/2,
        fun(I, M) -> add_identifier(I, M, LandingPageUrl, PublicHandle) end,
        fun add_creators/2,
        fun add_contributors/2,
        fun(I, M) -> add_publisher(I, M, ZoneName, ZoneUrl) end,
        fun add_dates/2,
        fun add_keywords/2,
        fun add_about/2,
        fun add_languages/2,
        fun add_license/2,
        fun add_rights/2,
        fun add_sources/2,
        fun add_relations/2,
        fun add_coverage/2,
        fun add_spatial/2,
        fun add_temporal/2,
        fun add_material/2,
        fun add_extent/2,
        fun add_encoding/2,
        fun add_distribution/2,
        fun add_web_pages_ref/2,
        fun(I, M) -> add_content_manifest_subject(I, M, ContentManifestJsonLdUrl) end,
        fun(I, M) -> add_catalog_and_page(I, M, LandingPageUrl, ZoneName, ZoneUrl) end,
        fun(I, M) -> add_dcat_supplemental(I, M, LandingPageUrl, ZoneName, ZoneUrl) end,
        fun add_access_info/2,
        fun set_dynamic_type/2
    ],
    lists:foldl(fun(F, Acc) -> F(Imo, Acc) end, Base, Funs).


%%%===================================================================
%%% Field mappers
%%%===================================================================

%% @private - uses public_handle (PID) as @id when available, otherwise landing URL
add_id(_Imo, M, Url, undefined) ->
    M#{<<"@id">> => Url};
add_id(_Imo, M, _Url, PublicHandle) ->
    M#{<<"@id">> => PublicHandle}.

%% @private - required by Google Dataset Search
add_url(_Imo, M, LandingPageUrl) ->
    M#{<<"url">> => LandingPageUrl}.

%% @private - required; primary title is the first non-AlternativeTitle.
%% Falls back to the first non-empty title, then "Untitled Dataset".
add_name(#imo_record{titles = Titles}, M) ->
    {PrimaryTitle, _AltTitles} = select_dataset_titles(Titles),
    Name = case PrimaryTitle of
        undefined -> <<"Untitled Dataset">>;
        T -> T
    end,
    M#{<<"name">> => Name}.

%% @private - maps all non-primary titles to Schema.org `alternateName`.
add_alternate_name(#imo_record{titles = Titles}, M) ->
    {_PrimaryTitle, AltValues} = select_dataset_titles(Titles),
    case AltValues of
        [] -> M;
        _  -> M#{<<"alternateName">> => unwrap_single(AltValues)}
    end.

%% @private - required; primary description is the first non-empty value.
%% Additional descriptions are emitted as dcterms:description (single or array).
%% WebResource descriptions are stored per-representation and handled by add_distribution/2.
add_description(#imo_record{descriptions = Descs}, M) ->
    DatasetDescs = [V || #imo_description{value = V} <- Descs, V =/= <<>>],
    case DatasetDescs of
        [] -> M#{<<"description">> => <<"No description provided.">>};
        [Primary | Rest] ->
            M1 = M#{<<"description">> => Primary},
            case Rest of
                [] -> M1;
                _  -> M1#{<<"dcterms:description">> => unwrap_single(Rest)}
            end
    end.

%% @private - emits all identifiers as Schema.org PropertyValue objects.
%% Primary identifiers come first; DOI values are normalized to https://doi.org/ URLs.
%% Falls back to public_handle or landing URL when identifiers = [].
add_identifier(#imo_record{identifiers = []}, M, LandingPageUrl, PublicHandle) ->
    Fallback = case PublicHandle of
        undefined -> LandingPageUrl;
        _ -> PublicHandle
    end,
    M#{<<"identifier">> => Fallback};
add_identifier(#imo_record{identifiers = Ids}, M, _LandingPageUrl, _PublicHandle) ->
    Primary = [I || #imo_identifier{is_primary = true} = I <- Ids],
    Rest = [I || #imo_identifier{is_primary = false} = I <- Ids],
    Mapped = lists:map(fun(#imo_identifier{value = V, type = T}) ->
        Val = case T of
            <<"DOI">> -> normalize_doi_url(V);
            _ -> V
        end,
        Base = #{<<"@type">> => <<"PropertyValue">>, <<"value">> => Val},
        maybe_put(<<"propertyID">>, T, Base)
    end, Primary ++ Rest),
    M#{<<"identifier">> => unwrap_single(Mapped)}.

%% @private
add_creators(#imo_record{creators = []}, M) -> M;
add_creators(#imo_record{creators = Cs}, M) ->
    Mapped = lists:map(fun convert_agent/1, Cs),
    M#{<<"creator">> => unwrap_single(Mapped)}.

%% @private
add_contributors(#imo_record{contributors = []}, M) -> M;
add_contributors(#imo_record{contributors = Cs}, M) ->
    Mapped = lists:map(fun convert_agent/1, Cs),
    M#{<<"contributor">> => unwrap_single(Mapped)}.

%% @private - falls back to zone name/url when publishers = [];
add_publisher(#imo_record{publishers = []}, M, ZoneName, ZoneUrl) ->
    M#{<<"publisher">> => #{
        <<"@type">> => <<"Organization">>,
        <<"name">> => ZoneName,
        <<"url">> => ZoneUrl
    }};
add_publisher(#imo_record{publishers = Ps}, M, _ZoneName, _ZoneUrl) ->
    Mapped = lists:map(fun convert_publisher/1, Ps),
    M#{<<"publisher">> => unwrap_single(Mapped)}.

%% @private - maps dates and publication_year to Schema.org date fields
%% Falls back to current date if no publication date is found (like RO-Crate)
add_dates(#imo_record{dates = [], publication_year = undefined}, M) ->
    %% No dates found - use current date as fallback
    {{Y, Mo, D}, _} = calendar:universal_time(),
    DateBin = iolist_to_binary(io_lib:format("~4..0B-~2..0B-~2..0B", [Y, Mo, D])),
    M#{<<"datePublished">> => DateBin};
add_dates(#imo_record{dates = Dates, publication_year = PubYear}, M) ->
    M1 = case PubYear of
        undefined -> M;
        _ -> M#{<<"datePublished">> => PubYear}
    end,
    Result = lists:foldl(fun
        (#imo_date{value = V, date_type = <<"Issued">>}, Acc) ->
            Acc#{<<"datePublished">> => V};
        (#imo_date{value = V, date_type = <<"Updated">>}, Acc) ->
            Acc#{<<"dateModified">> => V};
        (#imo_date{value = V, date_type = <<"Created">>}, Acc) ->
            Acc#{<<"dateCreated">> => V};
        (#imo_date{value = V, date_type = undefined}, Acc) ->
            case maps:is_key(<<"datePublished">>, Acc) of
                true -> Acc;
                false -> Acc#{<<"datePublished">> => V}
            end;
        (#imo_date{}, Acc) ->
            Acc
    end, M1, Dates),
    %% Ensure datePublished is set even after date processing
    case maps:is_key(<<"datePublished">>, Result) of
        true -> Result;
        false ->
            {{Y, Mo, D}, _} = calendar:universal_time(),
            DateBin = iolist_to_binary(io_lib:format("~4..0B-~2..0B-~2..0B", [Y, Mo, D])),
            Result#{<<"datePublished">> => DateBin}
    end.

%% @private - emits human-readable keywords; prefers value over value_uri.
%% Also marks if keywords were found for dynamic @type determination.
add_keywords(#imo_record{subjects = []}, M) -> M;
add_keywords(#imo_record{subjects = Ss}, M) ->
    Keywords = lists:filtermap(fun
        (#imo_subject{value = V}) when V =/= undefined, V =/= <<>> -> {true, V};
        (_) -> false
    end, Ss),
    case Keywords of
        [] -> M;
        _ -> 
            M#{
                <<"keywords">> => unwrap_single(Keywords),
                <<"__has_keywords__">> => true
            }
    end.

%% @private - sets @type dynamically:
%% - If keywords exist: use DefinedTermSet (more specialized)
%% - Otherwise: use Dataset (default type)
set_dynamic_type(#imo_record{subjects = Ss}, M) ->
    HasKeywords = maps:get(<<"__has_keywords__">>, M, false),
    Type = case {HasKeywords, Ss} of
        {true, [_ | _]} -> <<"DefinedTermSet">>;  %% Has actual keywords
        _ -> <<"Dataset">>                         %% Default or no keywords
    end,
    M2 = M#{<<"@type">> => Type},
    %% Remove internal marker
    maps:without([<<"__has_keywords__">>], M2).

%% @private - emits Schema.org DefinedTerm objects in "about" for subjects
%% that have a value_uri (controlled vocabulary entry).
add_about(#imo_record{subjects = Ss}, M) ->
    Terms = lists:filtermap(fun
        (#imo_subject{value_uri = Uri} = S) when Uri =/= undefined ->
            Term0 = #{<<"@type">> => <<"DefinedTerm">>, <<"@id">> => Uri},
            Term1 = case S#imo_subject.value of
                V when V =/= undefined, V =/= <<>> -> Term0#{<<"name">> => V};
                _ -> Term0
            end,
            Term2 = case S#imo_subject.scheme_uri of
                SU when SU =/= undefined -> Term1#{<<"inDefinedTermSet">> => SU};
                _ -> Term1
            end,
            {true, Term2};
        (_) -> false
    end, Ss),
    case Terms of
        [] -> M;
        _ -> M#{<<"about">> => unwrap_single(Terms)}
    end.

%% @private
add_languages(#imo_record{languages = []}, M) -> M;
add_languages(#imo_record{languages = Ls}, M) ->
    Values = [V || #imo_term{value = V} <- Ls, V =/= undefined],
    case Values of
        [] -> M;
        _  -> M#{<<"inLanguage">> => unwrap_single(Values)}
    end.

%% @private -- emits license info from the IMO record when present,
%% otherwise falls back to a hardcoded CC0 placeholder (so that the
%% manifest always advertises a license, which is required by several
%% FAIR assessment tools and Schema.org Dataset best practices).
%%
%% Both `license` (Schema.org) and `dcterms:license` are emitted with
%% the same value(s) for maximum interoperability.
add_license(#imo_record{licenses = []}, M) ->
    LicenseUrl = <<"https://creativecommons.org/publicdomain/zero/1.0/">>,
    M#{
        <<"license">>          => LicenseUrl,
        <<"dcterms:license">>  => LicenseUrl
    };
add_license(#imo_record{licenses = Licenses}, M) ->
    Values = lists:map(fun convert_license/1, Licenses),
    Unwrapped = unwrap_single(Values),
    M#{
        <<"license">>          => Unwrapped,
        <<"dcterms:license">>  => Unwrapped
    }.

%% @private - converts an #imo_license{} into the simplest JSON-LD shape
%% that carries all available info:
%%   - URI only           -> bare URL string
%%   - name only          -> bare name string
%%   - URI + name/SPDX id -> CreativeWork object with @id, name, identifier
convert_license(#imo_license{uri = Uri, name = undefined, identifier = undefined})
        when Uri =/= undefined ->
    Uri;
convert_license(#imo_license{uri = undefined, name = Name, identifier = undefined})
        when Name =/= undefined ->
    Name;
convert_license(#imo_license{uri = Uri, name = Name, identifier = Identifier}) ->
    Base = #{<<"@type">> => <<"CreativeWork">>},
    Base1 = maybe_put(<<"@id">>, Uri, Base),
    Base2 = maybe_put(<<"name">>, Name, Base1),
    maybe_put(<<"identifier">>, Identifier, Base2).

%% @private - maps rights to dcterms:rights.
%% uri values become {"@id": uri}; text values remain strings.
add_rights(#imo_record{rights = []}, M) -> M;
add_rights(#imo_record{rights = Rs}, M) ->
    Values = lists:filtermap(fun
        (#imo_rights{uri = Uri}) when Uri =/= undefined ->
            {true, #{<<"@type">> => <<"dcterms:RightsStatement">>, <<"@id">> => Uri}};
        (#imo_rights{text = Text}) when Text =/= undefined -> {true, Text};
        (_) -> false
    end, Rs),
    case Values of
        [] -> M;
        _ -> M#{<<"dcterms:rights">> => unwrap_single(Values)}
    end.

%% @private
add_sources(#imo_record{sources = []}, M) -> M;
add_sources(#imo_record{sources = Ss}, M) ->
    Values = [V || #imo_term{value = V} <- Ss, V =/= undefined],
    case Values of
        [] -> M;
        _  -> M#{<<"isBasedOn">> => unwrap_single(Values)}
    end.

%% @private - maps relations to Schema.org / dcterms properties.
%% IsPartOf and HasPart are promoted to their Schema.org equivalents,
%% and citation relations map to schema:citation;
%% all other relation types stay as dcterms:relation.
%% DOI/Handle values are normalized to resolvable URLs when possible.
add_relations(#imo_record{relations = []}, M) -> M;
add_relations(#imo_record{relations = Rs}, M) ->
    Grouped = lists:foldl(fun(#imo_related_resource{
        value = V, identifier_type = IT, relation_type = RT
    }, Acc) ->
        Key = case RT of
            <<"IsPartOf">> -> <<"isPartOf">>;
            <<"HasPart">>  -> <<"hasPart">>;
            <<"Cites">> -> <<"citation">>;
            <<"References">> -> <<"citation">>;
            _              -> <<"dcterms:relation">>
        end,
        NormV = normalize_relation_identifier(V, IT),
        Entry = as_link_or_text(NormV),
        maps:update_with(Key, fun(Old) -> [Entry | Old] end, [Entry], Acc)
    end, #{}, Rs),
    maps:fold(fun(Key, Vs, Acc) ->
        Acc#{Key => unwrap_single(Vs)}
    end, M, Grouped).

%% @private
add_coverage(#imo_record{coverage = []}, M) -> M;
add_coverage(#imo_record{coverage = Cs}, M) ->
    Values = [V || #imo_term{value = V} <- Cs, V =/= undefined],
    case Values of
        [] -> M;
        _  -> M#{<<"dcterms:coverage">> => unwrap_single(Values)}
    end.

%% @private -- combines dcterms:spatial terms and DataCite geoLocations
add_spatial(#imo_record{spatial = Sp, geo_locations = Geos}, M) ->
    TextValues = [V || #imo_term{value = V} <- Sp, V =/= undefined],
    GeoPlaces = lists:filtermap(fun geo_location_to_place/1, Geos),
    case {TextValues, GeoPlaces} of
        {[], []} -> M;
        {Ts, Gs} -> M#{<<"spatialCoverage">> => unwrap_single(Ts ++ Gs)}
    end.

%% @private
add_temporal(#imo_record{temporal = []}, M) -> M;
add_temporal(#imo_record{temporal = Ts}, M) ->
    Values = [V || #imo_term{value = V} <- Ts, V =/= undefined],
    case Values of
        [] -> M;
        _  -> M#{<<"temporalCoverage">> => unwrap_single(Values)}
    end.

%% @private -- maps digital_representations with relation=media_object
%% to encoding/MediaObject (EDM WebResources and isShownBy content).
add_encoding(#imo_record{digital_representations = Reps}, M) ->
    Items = lists:filtermap(fun(#imo_digital_representation{uri = Uri, id = Id, relation = Rel} = Rep) ->
        Url = case Uri of undefined -> Id; _ -> Uri end,
        case {Url, Rel} of
            {undefined, _}      -> false;
            {_, web_page}       -> false;  %% handled by add_is_shown_at
            {_, data_download}  -> false;  %% handled by add_distribution
            _ ->
                Base = #{<<"@type">> => <<"MediaObject">>, <<"url">> => Url},
                Formats = [V || #imo_term{value = V} <- Rep#imo_digital_representation.formats,
                                V =/= undefined],
                B1 = case Formats of
                    [F | _] -> Base#{<<"encodingFormat">> => F};
                    []      -> Base
                end,
                RepDescs = [V || #imo_description{value = V} <- Rep#imo_digital_representation.descriptions,
                                 V =/= undefined, V =/= <<>>],
                B2 = case RepDescs of
                    [] -> B1;
                    _  -> B1#{<<"description">> => lists:last(RepDescs)}
                end,
                %% Digitisation date
                B3 = maybe_put(<<"dateCreated">>, Rep#imo_digital_representation.created, B2),
                %% Creator of the digital representation (e.g. 3D model author)
                B4 = case Rep#imo_digital_representation.creators of
                    [] -> B3;
                    Creators ->
                        MappedC = lists:map(fun convert_agent/1, Creators),
                        B3#{<<"creator">> => unwrap_single(MappedC)}
                end,
                %% Per-representation identifiers (e.g. dc:identifier inside WebResource)
                B5 = case Rep#imo_digital_representation.identifiers of
                    [] -> B4;
                    RepIds ->
                        MappedIds = lists:map(fun(#imo_identifier{value = IV, type = IT}) ->
                            IdBase = #{<<"@type">> => <<"PropertyValue">>, <<"value">> => IV},
                            maybe_put(<<"propertyID">>, IT, IdBase)
                        end, RepIds),
                        B4#{<<"identifier">> => unwrap_single(MappedIds)}
                end,
                %% Raw data source (dcterms:isFormatOf)
                B6 = case Rep#imo_digital_representation.is_format_of of
                    [] -> B5;
                    RawUrls ->
                        RawObjs = [#{<<"@id">> => RU} || RU <- RawUrls],
                        B5#{<<"dcterms:isFormatOf">> => unwrap_single(RawObjs)}
                end,
                %% Paradata / documentation (dcterms:isReferencedBy) -> subjectOf CreativeWork
                B7 = case Rep#imo_digital_representation.is_referenced_by of
                    [] -> B6;
                    ParaUrls ->
                        ParaObjs = [#{<<"@id">> => PU, <<"@type">> => <<"CreativeWork">>} || PU <- ParaUrls],
                        B6#{<<"subjectOf">> => unwrap_single(ParaObjs)}
                end,
                {true, B7}
        end
    end, Reps),
    case Items of
        [] -> M;
        _  -> M#{<<"encoding">> => unwrap_single(Items)}
    end.

%% @private -- maps digital_representations with relation=data_download
%% to distribution/DataDownload (OpenAIRE oaire:file -- downloadable datasets).
add_distribution(#imo_record{digital_representations = Reps}, M) ->
    Items = lists:filtermap(fun
        (#imo_digital_representation{uri = Uri, relation = data_download, formats = Fmts}) when Uri =/= undefined ->
            Base = #{<<"@type">> => <<"DataDownload">>, <<"contentUrl">> => Uri},
            Formats = [V || #imo_term{value = V} <- Fmts, V =/= undefined],
            B1 = case Formats of
                [F | _] -> Base#{<<"encodingFormat">> => F};
                []      -> Base
            end,
            {true, B1};
        (_) -> false
    end, Reps),
    case Items of
        [] -> M;
        _  -> M#{<<"distribution">> => unwrap_single(Items)}
    end.


%% @private - maps medium (dcterms:medium) to the manifest.
%% Material of the CHO -- URI values become {@id}, text stays as string.
add_material(#imo_record{medium = []}, M) -> M;
add_material(#imo_record{medium = Ms}, M) ->
    Values = lists:filtermap(fun
        (#imo_term{uri = Uri}) when Uri =/= undefined -> {true, #{<<"@id">> => Uri}};
        (#imo_term{value = V}) when V =/= undefined -> {true, V};
        (_) -> false
    end, Ms),
    case Values of
        [] -> M;
        _  -> M#{<<"dcterms:medium">> => unwrap_single(Values)}
    end.

%% @private - maps EDM CHO extent (physical dimensions) to dcterms:extent.
add_extent(#imo_record{extent = []}, M) -> M;
add_extent(#imo_record{extent = Extent}, M) ->
    M#{<<"dcterms:extent">> => unwrap_single(Extent)}.

%% @private -- maps digital_representations with relation=web_page to subjectOf WebPage.
%% These are landing / context pages (EDM isShownAt), not the dataset itself.
add_web_pages_ref(#imo_record{digital_representations = Reps}, M) ->
    Pages = lists:filtermap(fun
        (#imo_digital_representation{uri = Uri, id = Id, relation = web_page}) ->
            case case Uri of undefined -> Id; _ -> Uri end of
                undefined -> false;
                Url -> {true, #{<<"@type">> => <<"WebPage">>, <<"url">> => Url}}
            end;
        (_) -> false
    end, Reps),
    case Pages of
        [] -> M;
        _  -> M#{<<"subjectOf">> => unwrap_single(Pages)}
    end.

%% @private - appends content-manifest-jsonld link to subjectOf,
%% preserving any existing is_shown_at entries.
add_content_manifest_subject(#imo_record{source_schema = Schema}, M, ContentManifestUrl) ->
    ManifestEntry = #{
        <<"@id">> => ContentManifestUrl,
        <<"@type">> => <<"CreativeWork">>,
        <<"encodingFormat">> => <<"application/ld+json">>,
        <<"prov:wasDerivedFrom">> => #{
            <<"@type">> => <<"prov:Entity">>,
            <<"name">> => source_schema_label(Schema)
        },
        <<"prov:wasGeneratedBy">> => #{
            <<"@type">> => <<"prov:Activity">>,
            <<"name">> => <<"Metadata schema crosswalk">>,
            <<"prov:wasAssociatedWith">> => #{
                <<"@type">> => <<"prov:SoftwareAgent">>,
                <<"name">> => <<"oz-worker metadata mapper">>
            }
        }
    },
    case maps:find(<<"subjectOf">>, M) of
        {ok, Existing} when is_list(Existing) ->
            M#{<<"subjectOf">> => [ManifestEntry | Existing]};
        {ok, Existing} when is_map(Existing) ->
            M#{<<"subjectOf">> => [Existing, ManifestEntry]};
        error ->
            M#{<<"subjectOf">> => ManifestEntry}
    end.

%% @private - always emits mainEntityOfPage (WebPage) and includedInDataCatalog.
add_catalog_and_page(_Imo, M, PageUrl, ZoneName, ZoneUrl) ->
    M#{
        <<"mainEntityOfPage">> => #{
            <<"@type">> => <<"WebPage">>,
            <<"@id">> => <<PageUrl/binary>>
        },
        <<"includedInDataCatalog">> => #{
            <<"@type">> => <<"DataCatalog">>,
            <<"name">> => ZoneName,
            <<"url">> => ZoneUrl
        }
    }.

%% @private - minimal DCAT overlay:
%% dcat:title, dcat:description + 5 key properties:
%% dcat:landingPage, dcat:keyword, dcat:theme, dcat:distribution, dcat:inCatalog.
add_dcat_supplemental(#imo_record{
    subjects = Subjects,
    digital_representations = Reps
}, M, LandingPageUrl, ZoneName, ZoneUrl) ->
    M1 = M#{
        <<"dcat:landingPage">> => #{<<"@id">> => LandingPageUrl},
        <<"dcat:inCatalog">> => #{
            <<"@type">> => <<"dcat:Catalog">>,
            <<"@id">> => ZoneUrl,
            <<"dcterms:title">> => ZoneName
        }
    },
    M2 = put_dcat_title(M, M1),
    M3 = put_dcat_description(M, M2),
    M4 = put_dcat_keywords(Subjects, M3),
    M5 = put_dcat_themes(Subjects, M4),
    put_dcat_distributions(Reps, M5, LandingPageUrl).

%% @private
put_dcat_title(SourceMap, M) ->
    case maps:find(<<"name">>, SourceMap) of
        {ok, Name} -> M#{<<"dcat:title">> => Name};
        error -> M
    end.

%% @private
put_dcat_description(SourceMap, M) ->
    case maps:find(<<"description">>, SourceMap) of
        {ok, Desc} -> M#{<<"dcat:description">> => Desc};
        error -> M
    end.

%% @private - maps subject labels to dcat:keyword.
put_dcat_keywords(Subjects, M) ->
    Keywords = lists:filtermap(fun
        (#imo_subject{value = V}) when V =/= undefined, V =/= <<>> -> {true, V};
        (_) -> false
    end, Subjects),
    case Keywords of
        [] -> M;
        _ -> M#{<<"dcat:keyword">> => unwrap_single(Keywords)}
    end.

%% @private - maps subject controlled vocabulary URIs to dcat:theme.
put_dcat_themes(Subjects, M) ->
    Themes = lists:filtermap(fun
        (#imo_subject{value_uri = Uri}) when Uri =/= undefined ->
            {true, #{<<"@id">> => Uri}};
        (_) ->
            false
    end, Subjects),
    case Themes of
        [] -> M;
        _ -> M#{<<"dcat:theme">> => unwrap_single(Themes)}
    end.

%% @private - maps downloadable representations to dcat:distribution.
%% If no direct download is known, uses landing page as a fallback accessURL.
put_dcat_distributions(Reps, M, LandingPageUrl) ->
    Distributions = lists:filtermap(fun dcat_distribution_from_representation/1, Reps),
    case Distributions of
        [] ->
            Fallback = #{
                <<"@type">> => <<"dcat:Distribution">>,
                <<"dcat:accessURL">> => #{<<"@id">> => LandingPageUrl}
            },
            M#{<<"dcat:distribution">> => Fallback};
        _ ->
            M#{<<"dcat:distribution">> => unwrap_single(Distributions)}
    end.

%% @private
dcat_distribution_from_representation(#imo_digital_representation{
    relation = data_download,
    uri = Uri,
    id = Id
}) ->
    Url = case Uri of
        undefined -> Id;
        _ -> Uri
    end,
    case Url of
        undefined ->
            false;
        _ ->
            {true, #{
                <<"@type">> => <<"dcat:Distribution">>,
                <<"dcat:downloadURL">> => #{<<"@id">> => Url},
                <<"dcat:accessURL">> => #{<<"@id">> => Url}
            }}
    end;
dcat_distribution_from_representation(_) ->
    false.

%% @private - hardcoded; all public shares are openly accessible, can be read by anyone
add_access_info(_Imo, M) ->
    M#{
        <<"isAccessibleForFree">> => true,
        <<"conditionsOfAccess">> => <<"Open access">>,
        <<"dcterms:accessRights">> => #{
            <<"@type">> => <<"DefinedTerm">>,
            <<"@id">> => <<"http://purl.org/coar/access_right/c_abf2">>,
            <<"name">> => <<"Open access">>,
            <<"termCode">> => <<"c_abf2">>,
            <<"inDefinedTermSet">> => <<"https://vocabularies.coar-repositories.org/access_rights/">>
        }
    }.


%%%===================================================================
%%% Helpers
%%%===================================================================

%% @private - inline publisher agent.
%% Publishers are almost always organizations; when name_type is not
%% explicitly "Personal", default to Organization.
-spec convert_publisher(#imo_agent{}) -> map().
convert_publisher(#imo_agent{name_type = <<"Personal">>} = Agent) ->
    convert_agent(Agent);
convert_publisher(Agent) ->
    convert_agent(Agent#imo_agent{name_type = <<"Organizational">>}).


%% @private - inline agent: emits all identifiers and all affiliations/
-spec convert_agent(#imo_agent{}) -> map().
convert_agent(#imo_agent{name = Name, name_type = <<"Organizational">>, identifiers = Ids, uri = Uri}) ->
    Base = #{<<"@type">> => <<"Organization">>, <<"name">> => Name},
    M1 = maybe_put(<<"url">>, Uri, Base),
    M2 = case Ids of
        [] -> M1;
        _  ->
            MappedIds = lists:map(fun convert_identifier/1, Ids),
            M1#{<<"identifier">> => unwrap_single(MappedIds)}
    end,
    RorUrls = [normalize_ror_url(V) || #imo_agent_identifier{value = V, scheme = <<"ROR">>} <- Ids],
    case RorUrls of
        [] -> M2;
        _  -> M2#{<<"sameAs">> => unwrap_single(RorUrls)}
    end;
convert_agent(#imo_agent{
    name = Name, family_name = FN, given_name = GN,
    identifiers = Ids, affiliations = Affs, uri = Uri
}) ->
    Base = #{<<"@type">> => <<"Person">>, <<"name">> => Name},
    M1 = maybe_put(<<"familyName">>, FN, Base),
    M2 = maybe_put(<<"givenName">>, GN, M1),
    %% All affiliations, each with optional identifier
    M3 = case Affs of
        [] -> M2;
        _  ->
            MappedAffs = lists:map(fun convert_affiliation/1, Affs),
            M2#{<<"affiliation">> => unwrap_single(MappedAffs)}
    end,
    %% All identifiers as PropertyValue list
    M4 = case Ids of
        [] -> M3;
        _  ->
            MappedIds = lists:map(fun convert_identifier/1, Ids),
            M3#{<<"identifier">> => unwrap_single(MappedIds)}
    end,
    %% sameAs for ORCID URIs (Google Dataset Search compatibility)
    OrcidUrls = [normalize_orcid_url(V) || #imo_agent_identifier{value = V, scheme = <<"ORCID">>} <- Ids],
    M5 = case OrcidUrls of
        [] -> M4;
        _  -> M4#{<<"sameAs">> => unwrap_single(OrcidUrls)}
    end,
    maybe_put(<<"url">>, Uri, M5).

%% @private - maps a single agent identifier to a PropertyValue.
-spec convert_identifier(#imo_agent_identifier{}) -> map().
convert_identifier(#imo_agent_identifier{value = V, scheme = S}) ->
    NormValue = case S of
        <<"ORCID">> -> normalize_orcid_url(V);
        <<"ROR">>   -> normalize_ror_url(V);
        _ -> V
    end,
    Base = #{<<"@type">> => <<"PropertyValue">>, <<"value">> => NormValue},
    maybe_put(<<"propertyID">>, S, Base).

%% @private - maps an affiliation to an Organization with optional identifier.
-spec convert_affiliation(#imo_affiliation{}) -> map().
convert_affiliation(#imo_affiliation{name = Name, identifier = Id, identifier_scheme = Scheme}) ->
    Base = #{<<"@type">> => <<"Organization">>, <<"name">> => Name},
    case Id of
        undefined -> Base;
        _ ->
            NormId = case Scheme of
                <<"ROR">> -> normalize_ror_url(Id);
                _ -> Id
            end,
            IdObj = #{<<"@type">> => <<"PropertyValue">>, <<"value">> => NormId},
            M1 = Base#{<<"identifier">> => maybe_put(<<"propertyID">>, Scheme, IdObj)},
            case Scheme of
                <<"ROR">> -> M1#{<<"sameAs">> => NormId};
                _ -> M1
            end
    end.


%% @private - converts a geo_location to a Schema.org Place, if it has data
-spec geo_location_to_place(#imo_geo_location{}) -> {true, map()} | false.
geo_location_to_place(#imo_geo_location{place = undefined, point = undefined, box = undefined}) ->
    false;
geo_location_to_place(#imo_geo_location{place = Place, point = Point, box = Box}) ->
    Base = #{<<"@type">> => <<"Place">>},
    M1 = maybe_put(<<"name">>, Place, Base),
    M2 = case Point of
        {Lat, Lon} ->
            M1#{<<"geo">> => #{
                <<"@type">> => <<"GeoCoordinates">>,
                <<"latitude">> => Lat,
                <<"longitude">> => Lon
            }};
        undefined ->
            case Box of
                {WLon, ELon, SLat, NLat} ->
                    M1#{<<"geo">> => #{
                        <<"@type">> => <<"GeoShape">>,
                        <<"box">> => iolist_to_binary(io_lib:format("~p ~p ~p ~p", [SLat, WLon, NLat, ELon]))
                    }};
                undefined -> M1
            end
    end,
    {true, M2}.

%% @private
-spec normalize_doi_url(binary()) -> binary().
normalize_doi_url(<<"doi:", DoiHandle/binary>>) ->
    <<"https://doi.org/", DoiHandle/binary>>;
normalize_doi_url(<<"10.", _/binary>> = DoiHandle) ->
    <<"https://doi.org/", DoiHandle/binary>>;
normalize_doi_url(Other) ->
    Other.

%% @private
-spec normalize_handle_url(binary()) -> binary().
normalize_handle_url(<<"https://hdl.handle.net/", _/binary>> = Url) -> Url;
normalize_handle_url(<<"http://hdl.handle.net/", Id/binary>>) ->
    <<"https://hdl.handle.net/", Id/binary>>;
normalize_handle_url(<<"hdl:", Id/binary>>) ->
    <<"https://hdl.handle.net/", Id/binary>>;
normalize_handle_url(Id) ->
    <<"https://hdl.handle.net/", Id/binary>>.

%% @private
-spec normalize_relation_identifier(binary(), undefined | binary()) -> binary().
normalize_relation_identifier(V, <<"DOI">>) -> normalize_doi_url(V);
normalize_relation_identifier(V, <<"Handle">>) -> normalize_handle_url(V);
normalize_relation_identifier(V, _Type) -> V.

%% @private
-spec normalize_orcid_url(binary()) -> binary().
normalize_orcid_url(<<"https://orcid.org/", _/binary>> = Url) -> Url;
normalize_orcid_url(<<"http://orcid.org/", Id/binary>>) ->
    <<"https://orcid.org/", Id/binary>>;
normalize_orcid_url(Id) ->
    <<"https://orcid.org/", Id/binary>>.

%% @private
-spec normalize_ror_url(binary()) -> binary().
normalize_ror_url(<<"https://ror.org/", _/binary>> = Url) -> Url;
normalize_ror_url(<<"http://ror.org/", Id/binary>>) ->
    <<"https://ror.org/", Id/binary>>;
normalize_ror_url(Id) ->
    <<"https://ror.org/", Id/binary>>.

%% @private -- wraps a value as {@id} if it looks like a URI, otherwise keeps as string.
as_link_or_text(<<"http", _/binary>> = Uri) -> #{<<"@id">> => Uri};
as_link_or_text(Text) -> Text.

%% @private
maybe_put(_K, undefined, M) -> M;
maybe_put(K, V, M) -> M#{K => V}.

%% @private
unwrap_single([Single]) -> Single;
unwrap_single(List) -> List.

%% @private Picks a primary title and remaining alternate titles.
%% Primary title preference:
%%   1. first non-AlternativeTitle
%%   2. fallback: first non-empty title
-spec select_dataset_titles([#imo_title{}]) -> {undefined | binary(), [binary()]}.
select_dataset_titles(Titles) ->
    TitlePairs = [{V, TT} || #imo_title{value = V, title_type = TT} <- Titles,
        V =/= undefined, V =/= <<>>],
    case take_first_non_alternative_title(TitlePairs) of
        {undefined, []} ->
            {undefined, []};
        {undefined, [{Primary, _} | Rest]} ->
            {Primary, [V || {V, _} <- Rest]};
        {{Primary, _}, Rest} ->
            {Primary, [V || {V, _} <- Rest]}
    end.

%% @private
-spec take_first_non_alternative_title([{binary(), undefined | binary()}]) ->
    {undefined | {binary(), undefined | binary()},
        [{binary(), undefined | binary()}]}.
take_first_non_alternative_title([]) ->
    {undefined, []};
take_first_non_alternative_title([{_V, TT} = Pair | T]) ->
    case TT =:= <<"AlternativeTitle">> of
        false ->
            {Pair, T};
        true ->
            {Found, Rest} = take_first_non_alternative_title(T),
            {Found, [Pair | Rest]}
    end.

%% @private - always includes all four vocabulary prefixes:
%% schema.org (default), dcterms, prov and dcat.
-spec build_context(#imo_record{}) -> map().
build_context(_Imo) ->
    #{<<"@vocab">> => <<"https://schema.org/">>,
      <<"dcterms">> => <<"http://purl.org/dc/terms/">>,
      <<"prov">> => <<"http://www.w3.org/ns/prov#">>,
      <<"dcat">> => <<"http://www.w3.org/ns/dcat#">>}.

%% @private
-spec source_schema_label(atom()) -> binary().
source_schema_label(Schema) -> atom_to_binary(Schema).

%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Converter: imo_record → Schema.org JSON-LD manifest for web discovery.
%%%
%%% Produces a single JSON-LD map (Schema.org Dataset) designed to be
%%% embedded in an HTML page as {@lt;script type="application/ld+json"@gt;}.
%%% The landing page is referenced as a separate WebPage entity via
%%% mainEntityOfPage (with a #page fragment to avoid @id collision).
%%% W3C PROV provenance is attached to the WebPage entity, describing
%%% the metadata transformation pipeline (source schema → IMO → JSON-LD).
%%%
%%% Purpose: FAIR F4 compliance — make the dataset findable by Google
%%% Dataset Search and other Schema.org-aware crawlers.
%%%
%%% Design decisions:
%%%   - Entities are inline (not separate @graph entries) because
%%%     search engines prefer flat, self-contained JSON-LD.
%%%   - Fallback values are applied for publisher and license
%%%     when the source metadata doesn't provide them.
%%%   - mainEntityOfPage and includedInDataCatalog are always set
%%%     using system-level information (zone URL, zone name).
%%%   - @id uses public_handle (PID) if available, otherwise landing URL
%%%     (cite-as pattern from the original handle_web_discovery module).
%%%   - @context uses @vocab for Schema.org, a "dcterms" prefix for
%%%     Dublin Core Terms properties that have no Schema.org equivalent
%%%     (rights, relation, coverage), and a "prov" prefix for W3C PROV
%%%     provenance metadata attached to the mainEntityOfPage WebPage.
%%% @end
%%%-------------------------------------------------------------------
-module(imo_to_manifest_jsonld).
-author("Adam Bista").

-include("metadata/imo.hrl").

-export([convert/4]).

%%--------------------------------------------------------------------
%% @doc
%% Converts an #imo_record{} into a Schema.org JSON-LD map for
%% embedding in HTML.
%%
%% LandingPageUrl            — canonical landing page URL for this share.
%% PublicHandle              — persistent identifier (PID), or undefined.
%% ContentManifestJsonLdUrl  — URL of the related content-manifest-jsonld
%%                             document (linked via subjectOf).
%%
%% Zone-level information (name, URL) is read on-the-fly from
%% oz_worker:get_name() / oz_worker:get_url().
%%
%% Returns a map ready for json_utils:encode/1.
%% @end
%%--------------------------------------------------------------------
-spec convert(#imo_record{}, binary(), undefined | binary(), binary()) -> map().
convert(#imo_record{} = Imo, LandingPageUrl, PublicHandle, ContentManifestJsonLdUrl) ->
    ZoneName = oz_worker:get_name(),
    ZoneUrl  = oz_worker:get_url(),
    Base = #{
        <<"@context">> => build_context(Imo),
        <<"@type">> => <<"Dataset">>
    },
    Funs = [
        fun(I, M) -> add_id(I, M, LandingPageUrl, PublicHandle) end,
        fun(I, M) -> add_url(I, M, LandingPageUrl) end,
        fun add_name/2,
        fun add_alternative_names/2,
        fun add_description/2,
        fun(I, M) -> add_identifier(I, M, LandingPageUrl, PublicHandle) end,
        fun add_alternate_identifiers/2,
        fun add_creators/2,
        fun add_contributors/2,
        fun(I, M) -> add_publisher(I, M, ZoneName, ZoneUrl) end,
        fun add_dates/2,
        fun add_keywords/2,
        fun add_languages/2,
        fun add_license/2,
        fun add_resource_type/2,
        fun add_rights/2,
        fun add_sources/2,
        fun add_relations/2,
        fun add_coverage/2,
        fun add_spatial/2,
        fun add_temporal/2,
        fun add_is_part_of/2,
        fun add_distribution/2,
        fun add_is_shown_at/2,
        fun(I, M) -> add_content_manifest_subject(I, M, ContentManifestJsonLdUrl) end,
        fun(I, M) -> add_catalog_and_page(I, M, LandingPageUrl, ZoneName, ZoneUrl) end,
        fun add_access_info/2
    ],
    lists:foldl(fun(F, Acc) -> F(Imo, Acc) end, Base, Funs).


%%%===================================================================
%%% Field mappers
%%%===================================================================

%% @private — @id uses PID (cite-as) if available, otherwise landing URL
add_id(_Imo, M, Url, undefined) ->
    M#{<<"@id">> => Url};
add_id(_Imo, M, _Url, PublicHandle) ->
    M#{<<"@id">> => PublicHandle}.

%% @private — url is REQUIRED for Google Dataset Search
add_url(_Imo, M, LandingPageUrl) ->
    M#{<<"url">> => LandingPageUrl}.

%% @private — name is REQUIRED
add_name(#imo_record{titles = []}, M) ->
    M#{<<"name">> => <<"Untitled Dataset">>};
add_name(#imo_record{titles = [#imo_title{value = T} | _]}, M) ->
    M#{<<"name">> => T}.

%% @private — alternate names (Schema.org `alternateName`)
add_alternative_names(#imo_record{alternative_titles = []}, M) -> M;
add_alternative_names(#imo_record{alternative_titles = Ts}, M) ->
    M#{<<"alternateName">> => unwrap_single([V || #imo_title{value = V} <- Ts])}.

%% @private — description is REQUIRED.
%% WebResource descriptions (description_type = "WebResource") are excluded —
%% they describe the digital representation, not the dataset. They are
%% routed to distribution.description by add_distribution/2.
add_description(#imo_record{descriptions = Descs}, M) ->
    DatasetDescs = [V || #imo_description{value = V, description_type = DT} <- Descs,
                         DT =/= <<"WebResource">>, V =/= <<>>],
    case DatasetDescs of
        [] -> M#{<<"description">> => <<"No description provided.">>};
        _ ->
            Combined = iolist_to_binary(lists:join(<<" ">>, DatasetDescs)),
            M#{<<"description">> => Combined}
    end.

%% @private — identifier from metadata; falls back to handle/landing URL
%% when no identifiers are present in the record.
add_identifier(#imo_record{identifiers = []}, M, LandingPageUrl, PublicHandle) ->
    Fallback = case PublicHandle of
        undefined -> LandingPageUrl;
        _ -> PublicHandle
    end,
    M#{<<"identifier">> => Fallback};
add_identifier(#imo_record{identifiers = Ids}, M, _LandingPageUrl, _PublicHandle) ->
    case [I || #imo_identifier{is_primary = true} = I <- Ids] of
        [#imo_identifier{value = V, type = <<"DOI">>} | _] ->
            M#{<<"identifier">> => normalize_doi_url(V)};
        [#imo_identifier{value = V} | _] ->
            M#{<<"identifier">> => V};
        [] ->
            #imo_identifier{value = V} = hd(Ids),
            M#{<<"identifier">> => V}
    end.

%% @private — alternate identifiers (DataCite alternateIdentifier) → Schema.org `sameAs`
%% DataCite: "An identifier other than the primary Identifier applied to the resource."
%% Only URL-like values are emitted, and only if they are not already the @id or url
%% (which would make sameAs a pure duplicate carrying no new information).
add_alternate_identifiers(#imo_record{identifiers = Ids}, M) ->
    AlreadyKnown = sets:from_list([
        V || K <- [<<"@id">>, <<"url">>], V <- [maps:get(K, M, undefined)], V =/= undefined
    ]),
    AltUrls = [V || #imo_identifier{is_primary = false, value = V} <- Ids,
                    is_url(V), not sets:is_element(V, AlreadyKnown)],
    case AltUrls of
        [] -> M;
        _  -> M#{<<"sameAs">> => unwrap_single(AltUrls)}
    end.

%% @private — inline persons/orgs (search engines prefer flat)
add_creators(#imo_record{creators = []}, M) -> M;
add_creators(#imo_record{creators = Cs}, M) ->
    Mapped = lists:map(fun agent_to_inline/1, Cs),
    M#{<<"creator">> => unwrap_single(Mapped)}.

%% @private — contributors (Schema.org `contributor`)
add_contributors(#imo_record{contributors = []}, M) -> M;
add_contributors(#imo_record{contributors = Cs}, M) ->
    Mapped = lists:map(fun agent_to_inline/1, Cs),
    M#{<<"contributor">> => unwrap_single(Mapped)}.

%% @private — fallback: if no publisher in metadata, use zone name
add_publisher(#imo_record{publishers = []}, M, ZoneName, ZoneUrl) ->
    M#{<<"publisher">> => #{
        <<"@type">> => <<"Organization">>,
        <<"name">> => ZoneName,
        <<"url">> => ZoneUrl
    }};
add_publisher(#imo_record{publishers = Ps}, M, _ZoneName, _ZoneUrl) ->
    %% Deduplicate — edm:dataProvider and edm:provider may carry the same
    %% value; emitting it twice would be semantically wrong.
    UniquePs = lists:usort(Ps),
    Mapped = [#{<<"@type">> => <<"Organization">>, <<"name">> => P} || P <- UniquePs],
    M#{<<"publisher">> => unwrap_single(Mapped)}.

%% @private
add_dates(#imo_record{dates = [], publication_year = undefined}, M) -> M;
add_dates(#imo_record{dates = Dates, publication_year = PubYear}, M) ->
    M1 = case PubYear of
        undefined -> M;
        _ -> M#{<<"datePublished">> => PubYear}
    end,
    lists:foldl(fun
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
    end, M1, Dates).

%% @private
add_keywords(#imo_record{subjects = []}, M) -> M;
add_keywords(#imo_record{subjects = Ss}, M) ->
    M#{<<"keywords">> => unwrap_single(Ss)}.

%% @private
add_languages(#imo_record{languages = []}, M) -> M;
add_languages(#imo_record{languages = Ls}, M) ->
    M#{<<"inLanguage">> => unwrap_single(Ls)}.

%% @private — license is not yet supported dynamically, always hardcoded.
%% TODO: VFS-XXXX resolve license from handle/share metadata when supported.
add_license(_Imo, M) ->
    M#{<<"license">> => <<"https://creativecommons.org/publicdomain/zero/1.0/">>}.

%% @private — resource type (Schema.org `additionalType`)
%% When a COAR/vocabulary URI is present, emit as {"@id": uri} (proper IRI reference).
%% The text label (e.g. "report") is added as "name" for human readability.
%% resourceTypeGeneral (e.g. "Dataset", "literature") is skipped when it duplicates
%% a @type already declared, as additionalType should add new information.
add_resource_type(#imo_record{resource_type = undefined}, M) -> M;
add_resource_type(#imo_record{resource_type = #imo_resource_type{uri = Uri, value = Val}}, M)
  when Uri =/= undefined ->
    TypeObj = case Val of
        V when V =/= undefined, V =/= <<>> ->
            #{<<"@id">> => Uri, <<"name">> => V};
        _ ->
            #{<<"@id">> => Uri}
    end,
    M#{<<"additionalType">> => TypeObj};
add_resource_type(#imo_record{resource_type = #imo_resource_type{value = Val, general = Gen}}, M) ->
    DeclaredTypes = sets:from_list(case maps:get(<<"@type">>, M, []) of
        L when is_list(L) -> L;
        T -> [T]
    end),
    %% general goes first as the more controlled term; free-text value second
    Candidates = [T || T <- [Gen, Val], T =/= undefined, T =/= <<>>,
                       not sets:is_element(T, DeclaredTypes)],
    case Candidates of
        [] -> M;
        _  -> M#{<<"additionalType">> => unwrap_single(Candidates)}
    end.

%% @private — rights statements (DCTerms `dcterms:rights`)
%% URI values are emitted as {"@id": uri} — proper IRI reference in JSON-LD.
%% Text-only values remain plain strings.
%% Deduplicated: EDM often carries the same edm:rights URI on both
%% WebResource and Aggregation; emitting it twice is redundant.
add_rights(#imo_record{rights = []}, M) -> M;
add_rights(#imo_record{rights = Rs}, M) ->
    Values = lists:filtermap(fun
        (#imo_rights{uri = Uri}) when Uri =/= undefined -> {true, #{<<"@id">> => Uri}};
        (#imo_rights{text = Text}) when Text =/= undefined -> {true, Text};
        (_) -> false
    end, Rs),
    Unique = dedup_rights(Values),
    case Unique of
        [] -> M;
        _ -> M#{<<"dcterms:rights">> => unwrap_single(Unique)}
    end.

%% @private — sources (Schema.org `isBasedOn`)
%% "A related resource from which the described resource is derived."
add_sources(#imo_record{sources = []}, M) -> M;
add_sources(#imo_record{sources = Ss}, M) ->
    M#{<<"isBasedOn">> => unwrap_single(Ss)}.

%% @private — relations (DCTerms `dcterms:relation`)
%% Generic related resources that don't fit a more specific property.
add_relations(#imo_record{relations = []}, M) -> M;
add_relations(#imo_record{relations = Rs}, M) ->
    M#{<<"dcterms:relation">> => unwrap_single(Rs)}.

%% @private — coverage (DCTerms `dcterms:coverage`)
%% Generic spatial or temporal coverage; not reliably splittable.
add_coverage(#imo_record{coverage = []}, M) -> M;
add_coverage(#imo_record{coverage = Cs}, M) ->
    M#{<<"dcterms:coverage">> => unwrap_single(Cs)}.

%% @private — spatial coverage (Schema.org `spatialCoverage`)
%% Recommended by Google Dataset Search.
add_spatial(#imo_record{spatial = []}, M) -> M;
add_spatial(#imo_record{spatial = Ss}, M) ->
    M#{<<"spatialCoverage">> => unwrap_single(Ss)}.

%% @private — temporal coverage (Schema.org `temporalCoverage`)
%% Recommended by Google Dataset Search.
add_temporal(#imo_record{temporal = []}, M) -> M;
add_temporal(#imo_record{temporal = Ts}, M) ->
    M#{<<"temporalCoverage">> => unwrap_single(Ts)}.

%% @private — isPartOf (Schema.org `isPartOf`)
%% E.g. collection or series the dataset belongs to.
add_is_part_of(#imo_record{is_part_of = []}, M) -> M;
add_is_part_of(#imo_record{is_part_of = Ps}, M) ->
    M#{<<"isPartOf">> => unwrap_single(Ps)}.

%% @private — build distribution from content_urls (EDM isShownBy, web_resource)
%% and formats. isShownAt URLs are excluded — they are contextual pages at the
%% provider, not downloadable representations. They are handled by add_is_shown_at
%% which emits them as subjectOf WebPage.
%%
%% WebResource descriptions (tagged with description_type = "WebResource") are
%% attached to each distribution item — they describe the digital representation
%% (e.g. "3D scan of the artifact"), not the dataset itself.
%%
%% encodingFormat prefers a real MIME type: first guessed from the URL extension,
%% then from format values that already look like MIME types (contain "/").
%% Vague labels like "3D" are dropped — Schema.org expects a proper media type.
add_distribution(#imo_record{content_urls = Urls, formats = Formats, descriptions = Descs}, M) ->
    DownloadUrls = [U || #imo_content_url{relation = R} = U <- Urls, R =/= is_shown_at],
    case DownloadUrls of
        [] -> M;
        _ ->
            WrDescs = [V || #imo_description{value = V, description_type = <<"WebResource">>} <- Descs],
            WrDesc = case WrDescs of
                [] -> undefined;
                _ -> iolist_to_binary(lists:join(<<" ">>, WrDescs))
            end,
            MimeFormats = [F || F <- Formats, is_mime_type(F)],
            Downloads = lists:map(fun(#imo_content_url{url = U}) ->
                Base = #{<<"@type">> => <<"DataDownload">>, <<"contentUrl">> => U},
                B1 = case guess_encoding_format(U) of
                    {ok, Mime} -> Base#{<<"encodingFormat">> => Mime};
                    error ->
                        case MimeFormats of
                            [F | _] -> Base#{<<"encodingFormat">> => F};
                            [] -> Base
                        end
                end,
                case WrDesc of
                    undefined -> B1;
                    _ -> B1#{<<"description">> => WrDesc}
                end
            end, DownloadUrls),
            M#{<<"distribution">> => unwrap_single(Downloads)}
    end.

%% @private — isShownAt URLs are contextual pages (not downloads).
%% EDM edm:isShownAt → a page showing the object in full information context.
%% Schema.org: subjectOf ("a WebPage about this entity") is the best semantic
%% fit. sameAs would be incorrect — it implies canonical identity of the same
%% resource, whereas isShownAt is a page *about* the resource at the provider.
%% Note: Google Dataset Search does not list subjectOf among its supported
%% properties, but using a semantically wrong property (sameAs) would be worse
%% than a correctly-typed but unindexed one.
add_is_shown_at(#imo_record{content_urls = Urls}, M) ->
    ShownAt = [U || #imo_content_url{url = U, relation = is_shown_at} <- Urls],
    case ShownAt of
        [] -> M;
        _  ->
            Pages = [#{<<"@type">> => <<"WebPage">>, <<"url">> => U} || U <- ShownAt],
            M#{<<"subjectOf">> => unwrap_single(Pages)}
    end.

%% @private — links to the related content-manifest-jsonld document via subjectOf.
%% If subjectOf already contains isShownAt entries, the new entry is appended.
add_content_manifest_subject(_Imo, M, ContentManifestUrl) ->
    ManifestEntry = #{
        <<"@id">> => ContentManifestUrl,
        <<"@type">> => <<"CreativeWork">>,
        <<"encodingFormat">> => <<"application/ld+json">>
    },
    case maps:find(<<"subjectOf">>, M) of
        {ok, Existing} when is_list(Existing) ->
            M#{<<"subjectOf">> => Existing ++ [ManifestEntry]};
        {ok, Existing} when is_map(Existing) ->
            M#{<<"subjectOf">> => [Existing, ManifestEntry]};
        error ->
            M#{<<"subjectOf">> => ManifestEntry}
    end.

%% @private — always set: mainEntityOfPage + includedInDataCatalog.
%% The WebPage @id uses a #page fragment to distinguish it from the
%% Dataset's @id — they are different entities (the data vs the page
%% describing it).
%%
%% W3C PROV provenance is attached to the WebPage, not the Dataset:
%% the Dataset itself wasn't generated by oz-worker — the metadata
%% manifest describing it was. prov:wasDerivedFrom points to the
%% source metadata record (EDM / DataCite / DC / OpenAIRE), and
%% prov:wasGeneratedBy describes the schema crosswalk activity.
add_catalog_and_page(#imo_record{source_schema = Schema}, M, PageUrl, ZoneName, ZoneUrl) ->
    M#{
        <<"mainEntityOfPage">> => #{
            <<"@type">> => <<"WebPage">>,
            <<"@id">> => <<PageUrl/binary, "#page">>,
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
        <<"includedInDataCatalog">> => #{
            <<"@type">> => <<"DataCatalog">>,
            <<"name">> => ZoneName,
            <<"url">> => ZoneUrl
        }
    }.

%% @private — open access info, matching the original handle_web_discovery fields
add_access_info(_Imo, M) ->
    M#{
        <<"isAccessibleForFree">> => true,
        <<"conditionsOfAccess">> => <<"Open access">>
    }.


%%%===================================================================
%%% Helpers
%%%===================================================================

%% @private — inline agent (flat, no @id references)
-spec agent_to_inline(#imo_agent{}) -> map().
agent_to_inline(#imo_agent{name = Name, name_type = <<"Organizational">>}) ->
    #{<<"@type">> => <<"Organization">>, <<"name">> => Name};
agent_to_inline(#imo_agent{
    name = Name, family_name = FN, given_name = GN, affiliation = Aff
}) ->
    Base = #{<<"@type">> => <<"Person">>, <<"name">> => Name},
    M1 = maybe_put(<<"familyName">>, FN, Base),
    M2 = maybe_put(<<"givenName">>, GN, M1),
    case Aff of
        undefined -> M2;
        _ -> M2#{<<"affiliation">> => #{<<"@type">> => <<"Organization">>, <<"name">> => Aff}}
    end.

%% @private
-spec normalize_doi_url(binary()) -> binary().
normalize_doi_url(<<"doi:", DoiHandle/binary>>) ->
    <<"https://doi.org/", DoiHandle/binary>>;
normalize_doi_url(<<"10.", _/binary>> = DoiHandle) ->
    <<"https://doi.org/", DoiHandle/binary>>;
normalize_doi_url(Other) ->
    Other.

%% @private
maybe_put(_K, undefined, M) -> M;
maybe_put(K, V, M) -> M#{K => V}.

%% @private
unwrap_single([Single]) -> Single;
unwrap_single(List) -> List.

%% @private — deduplicate rights values (maps and strings).
%% EDM often has the same edm:rights URI on both WebResource and Aggregation.
-spec dedup_rights([map() | binary()]) -> [map() | binary()].
dedup_rights(Values) ->
    dedup_rights(Values, sets:new(), []).

dedup_rights([], _Seen, Acc) ->
    lists:reverse(Acc);
dedup_rights([#{<<"@id">> := Uri} = V | Rest], Seen, Acc) ->
    case sets:is_element(Uri, Seen) of
        true -> dedup_rights(Rest, Seen, Acc);
        false -> dedup_rights(Rest, sets:add_element(Uri, Seen), [V | Acc])
    end;
dedup_rights([Text | Rest], Seen, Acc) when is_binary(Text) ->
    case sets:is_element(Text, Seen) of
        true -> dedup_rights(Rest, Seen, Acc);
        false -> dedup_rights(Rest, sets:add_element(Text, Seen), [Text | Acc])
    end.

%% @private — always includes prov prefix; dcterms added when needed.
-spec build_context(#imo_record{}) -> map().
build_context(#imo_record{rights = R, relations = Rel, coverage = C})
  when R =/= [] orelse Rel =/= [] orelse C =/= [] ->
    #{<<"@vocab">> => <<"https://schema.org/">>,
      <<"dcterms">> => <<"http://purl.org/dc/terms/">>,
      <<"prov">> => <<"http://www.w3.org/ns/prov#">>};
build_context(_) ->
    #{<<"@vocab">> => <<"https://schema.org/">>,
      <<"prov">> => <<"http://www.w3.org/ns/prov#">>}.

%% @private — human-readable label for the source metadata schema.
-spec source_schema_label(atom()) -> binary().
source_schema_label(dc) -> <<"Dublin Core (oai_dc) metadata record">>;
source_schema_label(datacite) -> <<"DataCite metadata record">>;
source_schema_label(openaire) -> <<"OpenAIRE metadata record">>;
source_schema_label(edm) -> <<"EDM (Europeana Data Model) metadata record">>.

%% @private
-spec is_url(binary()) -> boolean().
is_url(<<"http://", _/binary>>) -> true;
is_url(<<"https://", _/binary>>) -> true;
is_url(_) -> false.

%% @private — checks if a format value looks like a MIME type (contains "/").
-spec is_mime_type(binary()) -> boolean().
is_mime_type(V) -> binary:match(V, <<"/">>) =/= nomatch.

%% @private — guesses MIME type from URL file extension.
%% Returns {ok, MimeType} or error if the extension is unknown.
-spec guess_encoding_format(binary()) -> {ok, binary()} | error.
guess_encoding_format(Url) ->
    [Path | _] = binary:split(Url, [<<"?">>, <<"#">>]),
    Ext = string:lowercase(filename:extension(binary_to_list(Path))),
    case Ext of
        ".glb"  -> {ok, <<"model/gltf-binary">>};
        ".gltf" -> {ok, <<"model/gltf+json">>};
        ".obj"  -> {ok, <<"model/obj">>};
        ".stl"  -> {ok, <<"model/stl">>};
        ".ply"  -> {ok, <<"application/x-ply">>};
        ".pdf"  -> {ok, <<"application/pdf">>};
        ".jpg"  -> {ok, <<"image/jpeg">>};
        ".jpeg" -> {ok, <<"image/jpeg">>};
        ".png"  -> {ok, <<"image/png">>};
        ".tiff" -> {ok, <<"image/tiff">>};
        ".tif"  -> {ok, <<"image/tiff">>};
        ".csv"  -> {ok, <<"text/csv">>};
        ".json" -> {ok, <<"application/json">>};
        ".xml"  -> {ok, <<"application/xml">>};
        ".zip"  -> {ok, <<"application/zip">>};
        _ -> error
    end.

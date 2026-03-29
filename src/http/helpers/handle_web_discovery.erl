%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Builds the Schema.org JSON-LD document for a public share.
%%%
%%% On every GET, the raw XML metadata stored in od_handle is parsed
%%% into an IMO record and converted on-the-fly via
%%% imo_to_manifest_jsonld:convert/4. No caching is performed.
%%%
%%% The resulting JSON-LD is embedded in the landing page HTML inside a
%%% <script type="application/ld+json"> block, making the share
%%% discoverable by web crawlers (Google Dataset Search, etc.).
%%% @end
%%%-------------------------------------------------------------------
-module(handle_web_discovery).
-author("Adam Bista").

-include("datastore/oz_datastore_models.hrl").
-include("metadata/imo.hrl").
-include_lib("ctool/include/aai/aai.hrl").
-include_lib("ctool/include/logging.hrl").

-export([build_jsonld/3, build_landing_url/2, build_cite_as_data/1]).

%%%===================================================================
%%% API
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% Builds the absolute URL of the canonical landing page.
%% @end
%%--------------------------------------------------------------------
-spec build_landing_url(od_share:id(), cowboy_req:req()) -> binary().
build_landing_url(ShareId, Req) ->
    BaseUrl = build_base_url(Req),
    <<BaseUrl/binary, "/share/", ShareId/binary>>.

%%--------------------------------------------------------------------
%% @doc
%% Builds cite-as link data pointing to the persistent identifier.
%% @end
%%--------------------------------------------------------------------
-spec build_cite_as_data(map()) -> [{binary(), binary()}].
build_cite_as_data(ShareData) ->
    case maps:get(<<"handleId">>, ShareData, undefined) of
        undefined ->
            [];
        HandleId ->
            case handle_logic:get_public_data(?ROOT, HandleId) of
                {ok, HandleData} ->
                    case maps:get(<<"publicHandle">>, HandleData, undefined) of
                        undefined    -> [];
                        PublicHandle -> [{<<"cite-as">>, PublicHandle}]
                    end;
                _ ->
                    []
            end
    end.

%%--------------------------------------------------------------------
%% @doc
%% Builds the Schema.org JSON-LD document for a share.
%%
%% Reads the IMO record from od_handle, converts it to JSON-LD using
%% imo_to_manifest_jsonld. If no IMO is cached (old datasets), lazily
%% parses the raw metadata, stores the result, and converts.
%%
%% When no handle is associated with the share, returns a minimal
%% JSON-LD based on the share name and description.
%%
%% Returns JSON binary for embedding in the landing page HTML.
%% @end
%%--------------------------------------------------------------------
-spec build_jsonld(od_share:id(), map(), cowboy_req:req()) -> binary().
build_jsonld(ShareId, ShareData, Req) ->
    LandingUrl = build_landing_url(ShareId, Req),
    ContentManifestUrl = handle_signposting:build_content_manifest_jsonld_redirect_url(ShareId, Req),
    HandleId = maps:get(<<"handleId">>, ShareData, undefined),
    case HandleId of
        undefined ->
            build_minimal_jsonld(ShareData, LandingUrl, ContentManifestUrl);
        _ ->
            build_jsonld_from_handle(HandleId, LandingUrl, ContentManifestUrl)
    end.

%%%===================================================================
%%% Internal functions
%%%===================================================================

%% @private
%% @doc Builds JSON-LD from the od_handle record — parses raw metadata on every call.
-spec build_jsonld_from_handle(od_handle:id(), binary(), binary()) -> binary().
build_jsonld_from_handle(HandleId, LandingUrl, ContentManifestUrl) ->
    case od_handle:get(HandleId) of
        {ok, #document{value = #od_handle{
            public_handle = PublicHandle,
            metadata = RawMetadata,
            metadata_schema = MetadataSchema,
            creator = Creator,
            creation_time = CreationTime
        }}} ->
            Imo0 = parse_imo(HandleId, MetadataSchema, RawMetadata),
            Imo = enrich_imo_with_handle_defaults(Imo0, Creator, CreationTime),
            JsonLdMap = imo_to_manifest_jsonld:convert(Imo, LandingUrl, PublicHandle, ContentManifestUrl),
            json_utils:encode(JsonLdMap, [pretty]);
        {error, Reason} ->
            ?warning("Cannot read od_handle ~s for JSON-LD generation: ~p",
                [HandleId, Reason]),
            json_utils:encode(#{}, [pretty])
    end.

%% @private
%% @doc Parses raw XML metadata into an IMO record.
%% On any failure returns a bare-bones fallback IMO.
-spec parse_imo(od_handle:id(), od_handle:metadata_schema(), od_handle:raw_metadata()) ->
    #imo_record{}.
parse_imo(HandleId, MetadataSchema, RawMetadata) ->
    case oai_xml:parse(RawMetadata) of
        {ok, ParsedXml} ->
            case imo_parser:parse(MetadataSchema, ParsedXml) of
                {ok, Imo} ->
                    Imo;
                {error, Reason} ->
                    ?warning("Failed to parse IMO for handle ~s (schema ~s): ~p",
                        [HandleId, MetadataSchema, Reason]),
                    #imo_record{source_schema = dc}
            end;
        error ->
            ?warning("Failed to parse raw XML metadata for handle ~s", [HandleId]),
            #imo_record{source_schema = dc}
    end.

%% @private
%% @doc Enriches the parsed IMO with fallback values from the od_handle record.
%% If the metadata didn't provide any creators, falls back to the handle's
%% creator (the authenticated user who published the dataset).
%% If no publication date is present, falls back to the handle's creation_time.
-spec enrich_imo_with_handle_defaults(#imo_record{}, undefined | aai:subject(), non_neg_integer()) ->
    #imo_record{}.
enrich_imo_with_handle_defaults(Imo, Creator, CreationTime) ->
    Imo1 = maybe_add_fallback_creator(Imo, Creator),
    Imo2 = maybe_add_fallback_date(Imo1, CreationTime),
    ensure_dataset_keyword(Imo2).

%% @private
-spec maybe_add_fallback_creator(#imo_record{}, undefined | aai:subject()) -> #imo_record{}.
maybe_add_fallback_creator(#imo_record{creators = [_ | _]} = Imo, _) ->
    Imo;
maybe_add_fallback_creator(Imo, ?SUB(user, UserId)) ->
    case od_user:get_full_name(UserId) of
        {ok, FullName} ->
            Imo#imo_record{creators = [#imo_agent{name = FullName}]};
        {error, _} ->
            Imo
    end;
maybe_add_fallback_creator(Imo, _) ->
    Imo.

%% @private
-spec maybe_add_fallback_date(#imo_record{}, non_neg_integer()) -> #imo_record{}.
maybe_add_fallback_date(#imo_record{dates = [_ | _]} = Imo, _) ->
    Imo;
maybe_add_fallback_date(#imo_record{publication_year = PY} = Imo, _) when PY =/= undefined ->
    Imo;
maybe_add_fallback_date(Imo, CreationTime) when is_integer(CreationTime), CreationTime > 0 ->
    {{Y, M, D}, _} = calendar:gregorian_seconds_to_datetime(
        CreationTime + 62167219200  %% POSIX epoch → Gregorian seconds
    ),
    DateBin = iolist_to_binary(io_lib:format("~4..0B-~2..0B-~2..0B", [Y, M, D])),
    Imo#imo_record{dates = [#imo_date{value = DateBin, date_type = <<"Issued">>}]};
maybe_add_fallback_date(Imo, _) ->
    Imo.

%% @private
%% @doc Ensures "Dataset" is always present among keywords.
-spec ensure_dataset_keyword(#imo_record{}) -> #imo_record{}.
ensure_dataset_keyword(#imo_record{subjects = Subjects} = Imo) ->
    HasDataset = lists:any(fun(S) ->
        string:lowercase(binary_to_list(S)) =:= "dataset"
    end, Subjects),
    case HasDataset of
        true -> Imo;
        false -> Imo#imo_record{subjects = [<<"Dataset">> | Subjects]}
    end.

%% @private
%% @doc Builds a minimal JSON-LD for shares that have no associated handle.
-spec build_minimal_jsonld(map(), binary(), binary()) -> binary().
build_minimal_jsonld(ShareData, LandingUrl, ContentManifestUrl) ->
    Name = maps:get(<<"name">>, ShareData, <<"">>),
    Description = maps:get(<<"description">>, ShareData, <<"">>),
    Base = #{
        <<"@context">> => <<"https://schema.org">>,
        <<"@type">> => <<"Dataset">>,
        <<"@id">> => LandingUrl,
        <<"url">> => LandingUrl,
        <<"name">> => Name,
        <<"isAccessibleForFree">> => true,
        <<"conditionsOfAccess">> => <<"Open access">>,
        <<"subjectOf">> => #{
            <<"@id">> => ContentManifestUrl,
            <<"@type">> => <<"CreativeWork">>,
            <<"encodingFormat">> => <<"application/ld+json">>
        }
    },
    M1 = case Description of
        <<"">> -> Base;
        D -> Base#{<<"description">> => D}
    end,
    M2 = case oz_worker:get_name() of
        undefined -> M1;
        ZoneName -> M1#{<<"publisher">> => #{
            <<"@type">> => <<"Organization">>,
            <<"name">> => ZoneName
        }}
    end,
    json_utils:encode(M2, [pretty]).

%% @private
-spec build_base_url(cowboy_req:req()) -> binary().
build_base_url(Req) ->
    <<"https://", (cowboy_req:host(Req))/binary>>.

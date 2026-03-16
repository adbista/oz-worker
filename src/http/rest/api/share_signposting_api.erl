%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Implements FAIR Signposting for Onezone public share landing pages.
%%%
%%% Endpoints:
%%%   /share/:id               – HTTP 200 landing page; Link header → linkset
%%%   /share/:id/linkset       – RFC 9264 linkset document (cite-as/type/describedby)
%%%   /share/:id/metadata/:fmt – raw metadata XML
%%% @end
%%%-------------------------------------------------------------------
-module(share_signposting_api).
-author("Adam Bista").

-include("datastore/oz_datastore_models.hrl").
-include("http/gui_paths.hrl").
-include_lib("ctool/include/logging.hrl").

%% Signposting API
-export([
    build_landing_link_header/2,
    build_landing_url/2,
    build_linkset_url/2,
    build_jsonld_url/2,
    build_linkset_json/3,
    build_jsonld/3,
    build_signposting_data/3
]).

%% Metadata format utilities – shared with page_share_metadata
-export([
    metadata_format_to_path/1,
    schema_to_content_type/1,
    metadata_format_matches_schema/2
]).

%%%===================================================================
%%% Signposting API
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% Builds the HTTP "Link" header map for the landing page.
%% Contains a single link pointing to the linkset document:
%%   <linkset_url>; rel="linkset"; type="application/linkset+json"
%% @end
%%--------------------------------------------------------------------
-spec build_landing_link_header(od_share:id(), cowboy_req:req()) ->
    #{binary() => binary()}.
build_landing_link_header(ShareId, Req) ->
    LinksetUrl = build_linkset_url(ShareId, Req),
    Value = <<"<", LinksetUrl/binary,
              ">; rel=\"linkset\"; type=\"application/linkset+json\"">>,
    #{<<"link">> => Value}.

%%--------------------------------------------------------------------
%% @doc
%% Builds the absolute URL of the canonical landing page.
%% This URL is used as the "anchor" value inside the linkset document.
%% @end
%%--------------------------------------------------------------------
-spec build_landing_url(od_share:id(), cowboy_req:req()) -> binary().
build_landing_url(ShareId, Req) ->
    BaseUrl = build_base_url(Req),
    <<BaseUrl/binary, "/share/", ShareId/binary>>.

%%--------------------------------------------------------------------
%% @doc
%% Builds the absolute URL of the linkset document endpoint.
%% @end
%%--------------------------------------------------------------------
-spec build_linkset_url(od_share:id(), cowboy_req:req()) -> binary().
build_linkset_url(ShareId, Req) ->
    BaseUrl = build_base_url(Req),
    <<BaseUrl/binary, "/share/", ShareId/binary, "/linkset">>.

%%--------------------------------------------------------------------
%% @doc
%% Builds application/linkset+json document body.
%%
%% The document contains a single link context object anchored at the
%% canonical landing page URL, carrying:
%%   cite-as     – PID/DOI (omitted when the share has no handle)
%%   type        – Schema.org Dataset + AboutPage URIs
%%   describedby – direct XML endpoint + OAI-PMH GetRecord endpoint
%% @end
%%--------------------------------------------------------------------
-spec build_linkset_json(od_share:id(), map(), cowboy_req:req()) -> binary().
build_linkset_json(ShareId, ShareData, Req) ->
    LandingUrl = build_landing_url(ShareId, Req),
    SignData   = build_signposting_data(ShareId, ShareData, Req),

    CiteAsLinks = [#{<<"href">> => H, <<"type">> => <<"text/html">>} || {<<"cite-as">>, H} <- SignData],
    TypeLinks   = [#{<<"href">> => H} || {<<"type">>,    H} <- SignData],
    ItemLinks = [
        case T of
            {<<"item">>, H, Mime} ->
                #{<<"href">> => H, <<"type">> => Mime};
            {<<"item">>, H} ->
                #{<<"href">> => H}
        end
        || T <- SignData, element(1, T) =:= <<"item">>
    ],
    DescByLinks = [
        case T of
            {<<"describedby">>, H, Mime, undefined} ->
                #{<<"href">> => H, <<"type">> => Mime};
            {<<"describedby">>, H, Mime, Profile} ->
                #{<<"href">> => H, <<"type">> => Mime, <<"profile">> => Profile};
            {<<"describedby">>, H, Mime} ->
                #{<<"href">> => H, <<"type">> => Mime};
            {<<"describedby">>, H} ->
                #{<<"href">> => H}
        end
        || T <- SignData, element(1, T) =:= <<"describedby">>
    ],

    Ctx0 = #{<<"anchor">> => LandingUrl},
    Ctx1 = case CiteAsLinks of [] -> Ctx0; _ -> Ctx0#{<<"cite-as">>     => CiteAsLinks} end,
    Ctx2 = case TypeLinks   of [] -> Ctx1; _ -> Ctx1#{<<"type">>        => TypeLinks} end,
    Ctx3 = case ItemLinks   of [] -> Ctx2; _ -> Ctx2#{<<"item">>        => ItemLinks} end,
    Ctx4 = case DescByLinks of [] -> Ctx3; _ -> Ctx3#{<<"describedby">> => DescByLinks} end,

    json_utils:encode(#{<<"linkset">> => [Ctx4]}).

%%--------------------------------------------------------------------
%% @doc
%% Builds the Schema.org application/ld+json script content.
%%
%% Produces a Dataset / AboutPage JSON-LD document anchored at the
%% canonical landing page URL.  When a PID/DOI is available it is used
%% as @id and also exposed as the "identifier" property.
%%
%% Returns a pretty-printed JSON binary suitable for embedding inside
%% <script type="application/ld+json"> in the landing page HTML.
%% @end
%%--------------------------------------------------------------------
-spec build_jsonld(od_share:id(), map(), cowboy_req:req()) -> binary().
build_jsonld(ShareId, ShareData, Req) ->
    LandingUrl  = build_landing_url(ShareId, Req),
    Name        = maps:get(<<"name">>,        ShareData, <<"">>),
    Description = maps:get(<<"description">>, ShareData, <<"">>),

    CiteAs = case build_cite_as_data(ShareData) of
        [{<<"cite-as">>, Pid}] -> Pid;
        []                     -> undefined
    end,

    %% Prefer DOI as canonical @id; fall back to landing URL
    Id = case CiteAs of
        undefined -> LandingUrl;
        _         -> CiteAs
    end,

    Base = #{
        <<"@context">> => <<"https://schema.org/">>,
        <<"@type">>    => [<<"Dataset">>, <<"AboutPage">>],
        <<"@id">>      => Id,
        <<"url">>      => LandingUrl,
        <<"name">>     => Name
    },

    M1 = case Description of
        <<"">> -> Base;
        D      -> Base#{<<"description">> => D}
    end,
    M2 = case CiteAs of
        undefined -> M1;
        Pid2      -> M1#{<<"identifier">> => Pid2}
    end,
    M3 = M2#{
        <<"isAccessibleForFree">> => true,
        <<"conditionsOfAccess">> => <<"Open access">>,
        <<"license">> => <<"https://creativecommons.org/publicdomain/zero/1.0/">>
    },
    M4 = case resolve_publisher_name(ShareData) of
        undefined -> M3;
        PublisherName -> M3#{<<"publisher">> => #{
            <<"@type">> => <<"Organization">>,
            <<"name">> => PublisherName
        }}
    end,

    json_utils:encode(M4, [pretty]).


%%--------------------------------------------------------------------
%% @private
%% @doc
%% Resolves publisher name for JSON-LD manifest.
%% Preference: space.organization_name; fallback to Onezone name; otherwise "Onedata".
%% @end
%%--------------------------------------------------------------------
-spec resolve_publisher_name(map()) -> binary() | undefined.
resolve_publisher_name(ShareData) ->
    SpaceId = maps:get(<<"spaceId">>, ShareData, undefined),
    PublisherFromSpace = case SpaceId of
        undefined -> undefined;
        _ -> case od_space:get(SpaceId) of
            {ok, #document{value = #od_space{organization_name = OrgName}}} ->
                normalize_publisher_name(OrgName);
            _ -> undefined
        end
    end,
    case PublisherFromSpace of
        undefined -> case normalize_publisher_name(oz_worker:get_name()) of
            undefined -> <<"Onedata">>;
            Name -> Name
        end;
        _ -> PublisherFromSpace
    end.


%%--------------------------------------------------------------------
%% @private
%% @doc
%% Normalizes publisher name, returning undefined for empty values.
%% @end
%%--------------------------------------------------------------------
-spec normalize_publisher_name(binary() | undefined | list()) -> binary() | undefined.
normalize_publisher_name(undefined) -> undefined;
normalize_publisher_name(<<>>) -> undefined;
normalize_publisher_name(Name) when is_list(Name) -> normalize_publisher_name(list_to_binary(Name));
normalize_publisher_name(Name) when is_binary(Name) -> Name.


%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds the absolute URL of the JSON-LD manifest endpoint.
%% @end
%%--------------------------------------------------------------------
-spec build_jsonld_url(od_share:id(), cowboy_req:req()) -> binary().
build_jsonld_url(ShareId, Req) ->
    BaseUrl = build_base_url(Req),
    Path = ?SHARE_JSONLD_MANIFEST_URN(ShareId),
    <<BaseUrl/binary, Path/binary>>.
%%--------------------------------------------------------------------
%% @doc
%% Builds signposting data as a flat list of {Rel, Href[, Type[, Profile]]} tuples.
%% @end
%%--------------------------------------------------------------------
-spec build_signposting_data(od_share:id(), map(), cowboy_req:req()) ->
    [{binary(), binary()} |
     {binary(), binary(), binary()} |
     {binary(), binary(), binary(), binary() | undefined}].
build_signposting_data(ShareId, ShareData, Req) ->
    lists:flatten([
        build_cite_as_data(ShareData),
        build_type_data(),
        build_item_data(ShareId, Req),
        build_describedby_data(ShareId, ShareData, Req),
        build_jsonld_describedby_data(ShareId, Req)
    ]).




%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds describedby link data pointing to the JSON-LD manifest endpoint.
%% @end
%%--------------------------------------------------------------------
-spec build_jsonld_describedby_data(od_share:id(), cowboy_req:req()) ->
    [{binary(), binary(), binary()}].
build_jsonld_describedby_data(ShareId, Req) ->
    JsonLdUrl = build_jsonld_url(ShareId, Req),
    [{<<"describedby">>, JsonLdUrl, <<"application/ld+json">>}].
%%%===================================================================
%%% Metadata format utilities (shared with page_share_metadata)
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% Maps OAI-PMH metadata schema identifiers to URL-friendly path
%% segments used in /share/:id/metadata/:format endpoints.
%% Falls back to "datacite" for unknown schemas.
%% @end
%%--------------------------------------------------------------------
-spec metadata_format_to_path(binary()) -> binary().
metadata_format_to_path(<<"oai_dc">>)       -> <<"dc">>;
metadata_format_to_path(<<"edm">>)          -> <<"edm">>;
metadata_format_to_path(<<"datacite">>)     -> <<"datacite">>;
metadata_format_to_path(<<"oai_openaire">>) -> <<"openaire">>;
metadata_format_to_path(_)                  -> <<"dc">>. %% default fallback

%%--------------------------------------------------------------------
%% @doc
%% Returns the MIME Content-Type for a metadata schema.
%% EDM (Europeana Data Model) uses RDF/XML; all others use plain XML.
%% Note: no charset suffix — XML defaults to UTF-8 per RFC 7303.
%% @end
%%--------------------------------------------------------------------
-spec schema_to_content_type(binary()) -> binary().
schema_to_content_type(<<"edm">>) -> <<"application/rdf+xml">>;
schema_to_content_type(<<"datacite">>) -> <<"application/vnd.datacite.datacite+xml">>;
schema_to_content_type(_)         -> <<"application/xml">>.

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Returns {DirectProfile, OaiProfile} URIs for the "profile" attribute
%% of describedby links. oai_dc has distinct profiles for its two endpoints;
%% all other schemas return the same profile for both.
%% @end
%%--------------------------------------------------------------------
-spec schema_to_profiles(binary()) -> {binary() | undefined, binary() | undefined}.
schema_to_profiles(<<"oai_dc">>) ->
    {<<"http://purl.org/dc/elements/1.1/">>,
     <<"http://www.openarchives.org/OAI/2.0/oai_dc/">>};
schema_to_profiles(<<"oai_datacite">>) ->
    P = <<"http://datacite.org/schema/kernel-4">>,
    {P, P};
schema_to_profiles(<<"datacite">>) ->
    P = <<"http://datacite.org/schema/kernel-4">>,
    {P, P};
schema_to_profiles(<<"oai_openaire">>) ->
    P = <<"http://namespace.openaire.eu/schema/oaire/">>,
    {P, P};
schema_to_profiles(<<"edm">>) ->
    P = <<"http://www.europeana.eu/schemas/edm/">>,
    {P, P};
schema_to_profiles(_) ->
    {undefined, undefined}.

%%--------------------------------------------------------------------
%% @doc
%% Returns true when the URL format name matches the handle's OAI-PMH
%% schema, resolving known aliases (dc↔oai_dc, datacite↔oai_datacite, etc.).
%% @end
%%--------------------------------------------------------------------
-spec metadata_format_matches_schema(binary(), binary()) -> boolean().
metadata_format_matches_schema(RequestedFormat, MetadataSchema) ->
    case {RequestedFormat, MetadataSchema} of
        {<<"dc">>,       <<"oai_dc">>}       -> true;
        {<<"edm">>,      <<"edm">>}          -> true;
        {<<"datacite">>, <<"datacite">>}     -> true;
        {<<"datacite">>, <<"oai_datacite">>} -> true;
        {<<"openaire">>, <<"oai_openaire">>} -> true;
        {Format,         Format}             -> true;  %% exact match fallback
        _                                    -> false
    end.


%%%===================================================================
%%% Internal link builders
%%%===================================================================

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds cite-as link data pointing to the persistent identifier (DOI/PID).
%% Returns [] when the share has no handle or no public handle URL.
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
%% @private
%% @doc
%% Builds type link data using Schema.org URIs.
%% Dual-typing strategy:
%%   Dataset   – describes the content nature of the resource
%%   AboutPage – describes the landing page nature of the resource
%% @end
%%--------------------------------------------------------------------
-spec build_type_data() -> [{binary(), binary()}].
build_type_data() ->
    [
        {<<"type">>, <<"https://schema.org/Dataset">>},
        {<<"type">>, <<"https://schema.org/AboutPage">>}
    ].


%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds item link data pointing to the shared root object's content URL:
%%   /api/v3/onezone/shares/data/{file_id}/content
%% Returns [] when the share cannot be resolved.
%% @end
%%--------------------------------------------------------------------
-spec build_item_data(od_share:id(), cowboy_req:req()) -> [{binary(), binary(), binary()}].
build_item_data(ShareId, Req) ->
    BaseUrl = build_base_url(Req),
    case od_share:get(ShareId) of
        {ok, #document{value = #od_share{
            space = SpaceId,
            root_file_uuid = RootFileUuid
        }}} ->
            ShareGuid = file_id:pack_share_guid(RootFileUuid, SpaceId, ShareId),
            case file_id:guid_to_objectid(ShareGuid) of
                {ok, RootFileObjectId} ->
                    ContentUrl = <<
                        BaseUrl/binary,
                        "/api/v3/onezone/shares/data/",
                        RootFileObjectId/binary,
                        "/content"
                    >>,
                    [{<<"item">>, ContentUrl, <<"application/x-tar">>}];
                {error, _} ->
                    []
            end;
        {error, _} ->
            []
    end.

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds describedby link data pointing to metadata document endpoints.
%%
%% When the share has an associated handle, two endpoints are produced
%% in the handle's metadata schema:
%%   - direct XML endpoint:  /share/:id/metadata/:format
%%   - OAI-PMH GetRecord:    /oai_pmh?verb=GetRecord&...
%%
%% When there is no handle, falls back to the DataCite direct endpoint.
%% @end
%%--------------------------------------------------------------------
-spec build_describedby_data(od_share:id(), map(), cowboy_req:req()) ->
    [{binary(), binary(), binary()} |
     {binary(), binary(), binary(), binary() | undefined}].
build_describedby_data(ShareId, ShareData, Req) ->
    BaseUrl = build_base_url(Req),
    case maps:get(<<"handleId">>, ShareData, undefined) of
        undefined ->
            %% No handle – fall back to DataCite direct endpoint
            P   = <<"http://datacite.org/schema/kernel-4">>,
            Url = <<BaseUrl/binary, "/share/", ShareId/binary, "/metadata/datacite">>,
            [{<<"describedby">>, Url, <<"application/xml">>, P}];
        HandleId ->
            case handle_logic:get_public_data(?ROOT, HandleId) of
                {ok, HandleData} ->
                    Schema = maps:get(<<"metadataSchema">>, HandleData, <<"oai_dc">>),
                    build_describedby_for_schema(
                        BaseUrl, ShareId, HandleId, cowboy_req:host(Req), Schema
                    );
                _ ->
                    P   = <<"http://datacite.org/schema/kernel-4">>,
                    Url = <<BaseUrl/binary, "/share/", ShareId/binary, "/metadata/datacite">>,
                    [{<<"describedby">>, Url, <<"application/xml">>, P}]
            end
    end.

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds describedby entries for a specific metadata schema.
%% Produces both the direct /share/:id/metadata/:format endpoint and
%% the OAI-PMH GetRecord endpoint for the same format.
%% @end
%%--------------------------------------------------------------------
-spec build_describedby_for_schema(
    BaseUrl  :: binary(),
    ShareId  :: od_share:id(),
    HandleId :: od_handle:id(),
    Host     :: binary(),
    Schema   :: binary()
) -> [{binary(), binary(), binary()} |
      {binary(), binary(), binary(), binary() | undefined}].
build_describedby_for_schema(BaseUrl, ShareId, HandleId, Host, Schema) ->
    Path                        = metadata_format_to_path(Schema),
    MimeType                    = schema_to_content_type(Schema),
    {DirectProfile, _OaiProfile} = schema_to_profiles(Schema),
    OaiId     = <<"oai:", Host/binary, ":", HandleId/binary>>,
    OaiEnc    = http_utils:url_encode(OaiId),
    OaiUrl    = <<BaseUrl/binary, "/oai_pmh?verb=GetRecord&identifier=",
                  OaiEnc/binary, "&metadataPrefix=", Schema/binary>>,
    DirectUrl  = <<BaseUrl/binary, "/share/", ShareId/binary, "/metadata/", Path/binary>>,
    [
        {<<"describedby">>, DirectUrl, MimeType, DirectProfile},
        {<<"describedby">>, OaiUrl,    <<"text/xml">>, undefined}
    ].

%%%===================================================================
%%% Internal helpers
%%%===================================================================

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Derives the origin URL (scheme://host[:port]) from the Cowboy request.
%% Standard ports (443 for HTTPS, 80 for HTTP) are omitted.
%% @end
%%--------------------------------------------------------------------
-spec build_base_url(cowboy_req:req()) -> binary().
build_base_url(Req) ->
    Scheme = cowboy_req:scheme(Req),
    Host   = cowboy_req:host(Req),
    Port   = cowboy_req:port(Req),
    case {Scheme, Port} of
        {<<"https">>, 443} -> <<"https://", Host/binary>>;
        {<<"http">>,   80} -> <<"http://",  Host/binary>>;
        _ ->
            PortBin = integer_to_binary(Port),
            <<Scheme/binary, "://", Host/binary, ":", PortBin/binary>>
    end.

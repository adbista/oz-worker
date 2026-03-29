%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% NOTE: Signposting linkset/link-building logic has been moved to oneprovider.
%%% Only build_landing_url/2 and build_cite_as_data/1 are kept here because
%%% handle_web_discovery still uses them.
%%% @end
%%%-------------------------------------------------------------------
-module(handle_signposting).
-author("Adam Bista").

-include("datastore/oz_datastore_models.hrl").
-include("http/gui_paths.hrl").
-include_lib("ctool/include/logging.hrl").


-export([
    build_linkset_link_header/2,
    build_linkset_redirect_url/2,
    build_content_manifest_jsonld_redirect_url/2
]).

%%%===================================================================
%%% API
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% Builds the HTTP "Link" header map pointing to the linkset endpoint
%% on oneprovider (via shares/data redirector).
%% @end
%%--------------------------------------------------------------------
-spec build_linkset_link_header(od_share:id(), cowboy_req:req()) ->
    #{binary() => binary()}.
build_linkset_link_header(ShareId, Req) ->
    LinksetUrl = build_linkset_redirect_url(ShareId, Req),
    #{<<"link">> => <<"<", LinksetUrl/binary, ">; rel=\"linkset\"; type=\"application/linkset+json\"">>}.

%%--------------------------------------------------------------------
%% @doc
%% Builds the linkset URL that goes through the shares/data redirector
%% to oneprovider: /api/v3/onezone/shares/data/{objectid}/linkset
%% @end
%%--------------------------------------------------------------------
-spec build_linkset_redirect_url(od_share:id(), cowboy_req:req()) -> binary().
build_linkset_redirect_url(ShareId, Req) ->
    BaseUrl = build_base_url(Req),
    case od_share:get(ShareId) of
        {ok, #document{value = #od_share{
            space = SpaceId,
            root_file_uuid = RootFileUuid
        }}} ->
            ShareGuid = file_id:pack_share_guid(RootFileUuid, SpaceId, ShareId),
            case file_id:guid_to_objectid(ShareGuid) of
                {ok, RootFileObjectId} ->
                    <<BaseUrl/binary,
                      "/api/v3/onezone/shares/data/",
                      RootFileObjectId/binary,
                      "/linkset">>;
                {error, _} ->
                    <<BaseUrl/binary, "/share/", ShareId/binary, "/linkset">>
            end;
        {error, _} ->
            <<BaseUrl/binary, "/share/", ShareId/binary, "/linkset">>
    end.

%%--------------------------------------------------------------------
%% @doc
%% Builds the content-manifest-jsonld URL that goes through the shares/data
%% redirector to oneprovider:
%% /api/v3/onezone/shares/data/{objectid}/content-manifest-jsonld
%% @end
%%--------------------------------------------------------------------
-spec build_content_manifest_jsonld_redirect_url(od_share:id(), cowboy_req:req()) -> binary().
build_content_manifest_jsonld_redirect_url(ShareId, Req) ->
    BaseUrl = build_base_url(Req),
    case od_share:get(ShareId) of
        {ok, #document{value = #od_share{
            space = SpaceId,
            root_file_uuid = RootFileUuid
        }}} ->
            ShareGuid = file_id:pack_share_guid(RootFileUuid, SpaceId, ShareId),
            case file_id:guid_to_objectid(ShareGuid) of
                {ok, RootFileObjectId} ->
                    <<BaseUrl/binary,
                      "/api/v3/onezone/shares/data/",
                      RootFileObjectId/binary,
                      "/content-manifest-jsonld">>;
                {error, _} ->
                    <<BaseUrl/binary, "/share/", ShareId/binary, "/content-manifest-jsonld">>
            end;
        {error, _} ->
            <<BaseUrl/binary, "/share/", ShareId/binary, "/content-manifest-jsonld">>
    end.

%%%===================================================================
%%% Internal helpers
%%%===================================================================

-spec build_base_url(cowboy_req:req()) -> binary().
build_base_url(Req) ->
    <<"https://", (cowboy_req:host(Req))/binary>>.

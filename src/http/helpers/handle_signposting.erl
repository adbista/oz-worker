%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Builds signposting-related URLs for public shares.
%%%
%%% All URLs are built using the canonical Onezone domain (oz_worker:get_url())
%%% and are therefore stable regardless of the incoming request's Host header.
%%% @end
%%%-------------------------------------------------------------------
-module(handle_signposting).
-author("Adam Bista").

-include("datastore/oz_datastore_models.hrl").
-include("http/gui_paths.hrl").
-include_lib("ctool/include/logging.hrl").


-export([
    build_linkset_link_header/1,
    build_linkset_redirect_url/1,
    build_content_manifest_jsonld_redirect_url/1,
    build_root_content_redirect_url/1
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
-spec build_linkset_link_header(od_share:id()) ->
    #{binary() => binary()}.
build_linkset_link_header(ShareId) ->
    LinksetUrl = build_linkset_redirect_url(ShareId),
    #{<<"link">> => <<"<", LinksetUrl/binary, ">; rel=\"linkset\"; type=\"application/linkset+json\"">>}.

%%--------------------------------------------------------------------
%% @doc
%% Builds the linkset URL that goes through the shares/data redirector
%% to oneprovider: /api/v3/onezone/shares/data/{objectid}/linkset
%% @end
%%--------------------------------------------------------------------
-spec build_linkset_redirect_url(od_share:id()) -> binary().
build_linkset_redirect_url(ShareId) ->
    BaseUrl = oz_worker:get_url(),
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
-spec build_content_manifest_jsonld_redirect_url(od_share:id()) -> binary().
build_content_manifest_jsonld_redirect_url(ShareId) ->
    BaseUrl = oz_worker:get_url(),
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

%%--------------------------------------------------------------------
%% @doc
%% Builds the OZ-routed URL of the share's root file/folder:
%%   /api/v3/onezone/shares/data/{RootFileObjectId}
%% Note: no `/content' suffix — the root of a (detached) RO-Crate is
%% a Dataset entity, not directly downloadable. Use this as a public,
%% dereferenceable `@id' for the dataset; per-file/per-folder children
%% append `/content' separately when they are downloadable resources.
%% @end
%%--------------------------------------------------------------------
-spec build_root_content_redirect_url(od_share:id()) -> binary().
build_root_content_redirect_url(ShareId) ->
    BaseUrl = oz_worker:get_url(),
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
                      RootFileObjectId/binary>>;
                {error, _} ->
                    <<BaseUrl/binary, "/share/", ShareId/binary>>
            end;
        {error, _} ->
            <<BaseUrl/binary, "/share/", ShareId/binary>>
    end.

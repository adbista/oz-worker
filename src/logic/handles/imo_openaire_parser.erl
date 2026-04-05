%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Parser: OpenAIRE (oai_openaire) parsed XML -> imo_record.
%%%
%%% Accepts root element: <oaire:resource>.
%%% Delegates most element handling to imo_datacite_parser, since OpenAIRE
%%% uses the same DataCite element structure under a datacite: namespace.
%%% Only oaire:file is unique to this parser.
%%% @end
%%%-------------------------------------------------------------------
-module(imo_openaire_parser).
-author("Adam Bista").

-include("metadata/imo.hrl").
-include_lib("xmerl/include/xmerl.hrl").

-import(imo_parser_helpers, [extract_text/1, get_attr_value/2]).

-export([parse/1]).


%% Agent element name maps for OpenAIRE's datacite: namespace
-define(CREATOR_ELEMS, #{
    name => 'datacite:creatorName', family => 'datacite:familyName',
    given => 'datacite:givenName', affiliation => 'datacite:affiliation',
    name_id => 'datacite:nameIdentifier'
}).
-define(CONTRIBUTOR_ELEMS, #{
    name => 'datacite:contributorName', family => 'datacite:familyName',
    given => 'datacite:givenName', affiliation => 'datacite:affiliation',
    name_id => 'datacite:nameIdentifier'
}).
-define(FUNDING_ELEMS, #{
    funder_name => 'oaire:funderName', funder_id => 'oaire:funderIdentifier',
    award_number => 'oaire:awardNumber', award_title => 'oaire:awardTitle'
}).


-spec parse(#xmlElement{}) -> {ok, #imo_record{}} | {error, invalid_metadata}.
parse(#xmlElement{name = 'oaire:resource', content = Content}) ->
    Imo = lists:foldl(fun process_openaire_child/2, #imo_record{source_schema = openaire}, Content),
    {ok, Imo};
parse(_) ->
    {error, invalid_metadata}.


%%%===================================================================
%%% Top-level children of <oaire:resource>
%%%===================================================================

%% @private
-spec process_openaire_child(term(), #imo_record{}) -> #imo_record{}.

process_openaire_child(#xmlElement{name = 'datacite:identifier', attributes = Attrs, content = TC}, Imo) ->
    imo_datacite_parser:handle_identifier(Attrs, TC, Imo);
process_openaire_child(#xmlElement{name = 'datacite:alternateIdentifiers', content = Children}, Imo) ->
    imo_datacite_parser:handle_alt_identifiers(Children, 'datacite:alternateIdentifier', Imo);
process_openaire_child(#xmlElement{name = 'datacite:titles', content = Children}, Imo) ->
    imo_datacite_parser:handle_titles(Children, 'datacite:title', Imo);
process_openaire_child(#xmlElement{name = 'datacite:creators', content = Children}, Imo) ->
    imo_datacite_parser:handle_creators(Children, 'datacite:creator', ?CREATOR_ELEMS, Imo);
process_openaire_child(#xmlElement{name = 'datacite:contributors', content = Children}, Imo) ->
    imo_datacite_parser:handle_contributors(Children, 'datacite:contributor', ?CONTRIBUTOR_ELEMS, Imo);
process_openaire_child(#xmlElement{name = 'datacite:publisher', attributes = Attrs, content = TC}, Imo) ->
    imo_datacite_parser:handle_publisher(Attrs, TC, Imo);
process_openaire_child(#xmlElement{name = 'datacite:publicationYear', content = TC}, Imo) ->
    imo_datacite_parser:handle_publication_year(TC, Imo);
process_openaire_child(#xmlElement{name = 'dc:language', content = TC}, Imo) ->
    imo_datacite_parser:handle_language(TC, Imo);
process_openaire_child(#xmlElement{name = 'datacite:dates', content = Children}, Imo) ->
    imo_datacite_parser:handle_dates(Children, 'datacite:date', Imo);
process_openaire_child(#xmlElement{name = 'oaire:resourceType', attributes = Attrs, content = TC}, Imo) ->
    imo_datacite_parser:handle_resource_type(Attrs, TC, Imo);
process_openaire_child(#xmlElement{name = 'datacite:descriptions', content = Children}, Imo) ->
    imo_datacite_parser:handle_descriptions(Children, 'datacite:description', Imo);
process_openaire_child(#xmlElement{name = 'datacite:subjects', content = Children}, Imo) ->
    imo_datacite_parser:handle_subjects(Children, 'datacite:subject', Imo);
process_openaire_child(#xmlElement{name = 'datacite:relatedIdentifiers', content = Children}, Imo) ->
    imo_datacite_parser:handle_related_identifiers(Children, 'datacite:relatedIdentifier', Imo);
process_openaire_child(#xmlElement{name = 'datacite:formats', content = Children}, Imo) ->
    imo_datacite_parser:handle_formats(Children, 'datacite:format', Imo);
process_openaire_child(#xmlElement{name = 'datacite:sizes', content = Children}, Imo) ->
    imo_datacite_parser:handle_sizes(Children, 'datacite:size', Imo);
process_openaire_child(#xmlElement{name = 'datacite:rights', attributes = Attrs, content = TC}, Imo) ->
    imo_datacite_parser:handle_rights_element(Attrs, TC, Imo);
process_openaire_child(#xmlElement{name = 'oaire:fundingReferences', content = Children}, Imo) ->
    imo_datacite_parser:handle_funding_refs(Children, 'oaire:fundingReference', ?FUNDING_ELEMS, Imo);

%% <oaire:file mimeType="application/pdf">https://example.org/file.pdf</oaire:file>
%% OpenAIRE-only: downloadable file URL -> DataDownload in distribution.
process_openaire_child(#xmlElement{name = 'oaire:file', attributes = Attrs, content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        Url ->
            MimeType = get_attr_value(mimeType, Attrs),
            Formats = case MimeType of
                undefined -> [];
                MT -> [#imo_term{value = MT}]
            end,
            Rep = #imo_digital_representation{uri = Url, formats = Formats, relation = data_download},
            Imo#imo_record{digital_representations = [Rep | Imo#imo_record.digital_representations]}
    end;

%% Ignore unknown elements and whitespace
process_openaire_child(_, Imo) ->
    Imo.

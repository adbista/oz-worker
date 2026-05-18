%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Parser: EDM / Eureka3D parsed XML -> imo_record.
%%%
%%% Accepts root element: <rdf:RDF>.
%%% Decomposes EDM structure into semantic IMO fields:
%%%   edm:ProvidedCHO  -> titles, identifiers, creators,
%%%                      contributors, publishers, subjects, descriptions,
%%%                      languages, dates, rights, resource_types, formats,
%%%                      sources, relations, coverage, spatial, temporal,
%%%                      medium, extent
%%%   edm:WebResource  -> digital_representations of the provided CHO (per-resource descriptions,
%%%                      formats, rights, creators, identifiers, etc.)
%%%   ore:Aggregation  -> publishers (dataProvider/provider), rights (edm:rights)
%%% @end
%%%-------------------------------------------------------------------
-module(imo_edm_parser).
-author("Adam Bista").

-include("metadata/imo.hrl").
-include_lib("xmerl/include/xmerl.hrl").

-import(imo_parser_helpers, [
    extract_text/1, get_attr_value/2, normalize_empty/1,
    get_rdf_resource/1, get_rdf_about/1,
    parse_text_uri_term/2, parse_text_uri_agent/2
]).

-export([parse/1]).


-spec parse(#xmlElement{}) -> {ok, #imo_record{}} | {error, invalid_metadata}.
parse(#xmlElement{name = 'rdf:RDF', content = Children}) ->
    %% First pass: extract URI -> relation mapping from ore:Aggregation
    %% (edm:isShownAt, edm:isShownBy, edm:object)
    RelMap = build_relation_map(Children),
    %% Second pass: process all elements using the relation map
    Imo = lists:foldl(fun(Child, Acc) -> process_rdf_child(Child, Acc, RelMap) end,
        #imo_record{source_schema = edm}, Children),
    {ok, Imo};
parse(_) ->
    {error, invalid_metadata}.


%%%===================================================================
%%% Top-level children of <rdf:RDF>
%%%===================================================================

%% @private
-spec process_rdf_child(term(), #imo_record{}, map()) -> #imo_record{}.

%% <edm:ProvidedCHO rdf:about="...">...</edm:ProvidedCHO>
%% The rdf:about URI is the primary identifier of the Cultural Heritage Object.
process_rdf_child(#xmlElement{name = 'edm:ProvidedCHO', attributes = Attrs, content = Children}, Imo, _RelMap) ->
    Imo1 = case get_rdf_about(Attrs) of
        undefined -> Imo;
        ChoId ->
            Imo#imo_record{identifiers = [
                #imo_identifier{value = ChoId, is_primary = true}
                | Imo#imo_record.identifiers
            ]}
    end,
    lists:foldl(fun process_provided_cho_child/2, Imo1, Children);

%% <edm:WebResource>...</edm:WebResource>
%% Each WebResource is parsed into a separate #imo_digital_representation{}.
%% RelMap (built from ore:Aggregation) maps URI -> web_page | media_object.
%% If this WebResource's URI is not in the map, it defaults to media_object
%% (a standalone digital file not explicitly referenced in the aggregation).
process_rdf_child(#xmlElement{name = 'edm:WebResource', attributes = Attrs, content = Children}, Imo, RelMap) ->
    WrId = get_rdf_about(Attrs),
    Relation = maps:get(WrId, RelMap, media_object),
    Rep0 = #imo_digital_representation{id = WrId, relation = Relation},
    Rep = lists:foldl(fun process_web_resource_child/2, Rep0, Children),
    Imo#imo_record{
        digital_representations = [Rep | Imo#imo_record.digital_representations]
    };

%% <ore:Aggregation>
process_rdf_child(#xmlElement{name = 'ore:Aggregation', content = Children}, Imo, _RelMap) ->
    lists:foldl(fun process_aggregation_child/2, Imo, Children);

%% Ignore other top-level elements
process_rdf_child(_, Imo, _RelMap) ->
    Imo.


%%%===================================================================
%%% Children of edm:ProvidedCHO
%%%===================================================================

%% @private
-spec process_provided_cho_child(term(), #imo_record{}) -> #imo_record{}.

%% <dc:title xml:lang="en">Title</dc:title>
process_provided_cho_child(#xmlElement{name = 'dc:title', attributes = Attrs, content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V ->
            Lang = get_attr_value('xml:lang', Attrs),
            Title = #imo_title{value = V, lang = Lang},
            Imo#imo_record{titles = Imo#imo_record.titles ++ [Title]}
    end;

%% <dc:type>book</dc:type> or <dc:type rdf:resource="http://vocab.../"/>
process_provided_cho_child(#xmlElement{name = 'dc:type', attributes = Attrs, content = TC}, Imo) ->
    Text = extract_text(TC),
    Uri = get_rdf_resource(Attrs),
    Value = case Text of <<>> -> undefined; _ -> Text end,
    case {Value, Uri} of
        {undefined, undefined} -> Imo;
        _ ->
            Imo#imo_record{resource_types = [
                #imo_resource_type{value = Value, uri = Uri}
                | Imo#imo_record.resource_types
            ]}
    end;

%% <dc:language>deu</dc:language> or <dc:language rdf:resource="http://lexvo.org/..."/>
process_provided_cho_child(#xmlElement{name = 'dc:language', attributes = Attrs, content = TC}, Imo) ->
    case parse_text_uri_term(Attrs, TC) of
        skip -> Imo;
        Term -> Imo#imo_record{languages = [Term | Imo#imo_record.languages]}
    end;

%% <edm:type>TEXT</edm:type>
process_provided_cho_child(#xmlElement{name = 'edm:type', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        General ->
            Imo#imo_record{resource_types = [
                #imo_resource_type{general = General}
                | Imo#imo_record.resource_types
            ]}
    end;

%% <dcterms:isPartOf>EUreka3D</dcterms:isPartOf> or rdf:resource
process_provided_cho_child(#xmlElement{name = 'dcterms:isPartOf', attributes = Attrs, content = TC}, Imo) ->
    case parse_text_uri_term(Attrs, TC) of
        skip -> Imo;
        #imo_term{value = Val} ->
            Imo#imo_record{relations = [
                #imo_related_resource{value = Val, relation_type = <<"IsPartOf">>}
                | Imo#imo_record.relations
            ]}
    end;

%% <dc:identifier>some/internal/identifier/123456</dc:identifier>
process_provided_cho_child(#xmlElement{name = 'dc:identifier', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V ->
            Imo#imo_record{identifiers = [
                #imo_identifier{value = V}
                | Imo#imo_record.identifiers
            ]}
    end;

%% <dc:description xml:lang="en">...</dc:description> inside ProvidedCHO
process_provided_cho_child(#xmlElement{name = 'dc:description', attributes = Attrs, content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V ->
            Lang = get_attr_value('xml:lang', Attrs),
            Desc = #imo_description{value = V, lang = Lang},
            Imo#imo_record{descriptions = Imo#imo_record.descriptions ++ [Desc]}
    end;

%% <dc:creator>Author Name</dc:creator> or <dc:creator rdf:resource="http://viaf.org/..."/>
process_provided_cho_child(#xmlElement{name = 'dc:creator', attributes = Attrs, content = TC}, Imo) ->
    case parse_text_uri_agent(Attrs, TC) of
        skip -> Imo;
        Agent -> Imo#imo_record{creators = [Agent | Imo#imo_record.creators]}
    end;

%% <dc:contributor>Contributor</dc:contributor> or <dc:contributor rdf:resource="..."/>
process_provided_cho_child(#xmlElement{name = 'dc:contributor', attributes = Attrs, content = TC}, Imo) ->
    case parse_text_uri_agent(Attrs, TC) of
        skip -> Imo;
        Agent -> Imo#imo_record{contributors = [Agent | Imo#imo_record.contributors]}
    end;

%% <dc:publisher>Publisher</dc:publisher> or <dc:publisher rdf:resource="..."/>
process_provided_cho_child(#xmlElement{name = 'dc:publisher', attributes = Attrs, content = TC}, Imo) ->
    case parse_text_uri_agent(Attrs, TC) of
        skip -> Imo;
        Agent -> Imo#imo_record{publishers = [Agent | Imo#imo_record.publishers]}
    end;

%% <dc:subject>keyword</dc:subject> or <dc:subject rdf:resource="http://vocab.../"/>
process_provided_cho_child(#xmlElement{name = 'dc:subject', attributes = Attrs, content = TC}, Imo) ->
    Text = extract_text(TC),
    RdfRes = get_rdf_resource(Attrs),
    Lang = get_attr_value('xml:lang', Attrs),
    Subject = case {Text, RdfRes} of
        {<<>>, undefined} -> undefined;
        {<<>>, Uri}       -> #imo_subject{value = Uri, value_uri = Uri, lang = Lang};
        {V, undefined}    -> #imo_subject{value = V, lang = Lang};
        {V, Uri}          -> #imo_subject{value = V, value_uri = Uri, lang = Lang}
    end,
    case Subject of
        undefined -> Imo;
        _         -> Imo#imo_record{subjects = [Subject | Imo#imo_record.subjects]}
    end;

%% <dc:date>2024-01-01</dc:date>
process_provided_cho_child(#xmlElement{name = 'dc:date', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V ->
            Imo#imo_record{dates = [
                #imo_date{value = V}
                | Imo#imo_record.dates
            ]}
    end;

%% <dcterms:created>2023-06-15</dcterms:created>
process_provided_cho_child(#xmlElement{name = 'dcterms:created', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V ->
            Imo#imo_record{dates = [
                #imo_date{value = V, date_type = <<"Created">>}
                | Imo#imo_record.dates
            ]}
    end;

%% <dcterms:issued>2024-01-01</dcterms:issued>
process_provided_cho_child(#xmlElement{name = 'dcterms:issued', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V ->
            Imo#imo_record{dates = [
                #imo_date{value = V, date_type = <<"Issued">>}
                | Imo#imo_record.dates
            ]}
    end;

%% <dc:rights xml:lang="en">text</dc:rights> or <dc:rights rdf:resource="http://..."/>
process_provided_cho_child(#xmlElement{name = 'dc:rights', attributes = Attrs, content = TC}, Imo) ->
    Lang = get_attr_value('xml:lang', Attrs),
    case get_rdf_resource(Attrs) of
        undefined ->
            case extract_text(TC) of
                <<>> -> Imo;
                V -> Imo#imo_record{rights = [
                    #imo_rights{text = V, lang = Lang} | Imo#imo_record.rights
                ]}
            end;
        Uri ->
            Imo#imo_record{rights = [
                #imo_rights{uri = Uri, lang = Lang} | Imo#imo_record.rights
            ]}
    end;

%% <dcterms:license rdf:resource="https://creativecommons.org/licenses/by/4.0/"/>
%% or <dcterms:license>Creative Commons Attribution 4.0</dcterms:license>
%% License is a distinct concept from rights (edm:rights / dc:rights) and is
%% stored in Imo#imo_record.licenses, not Imo#imo_record.rights.
process_provided_cho_child(#xmlElement{name = 'dcterms:license', attributes = Attrs, content = TC}, Imo) ->
    Lang = get_attr_value('xml:lang', Attrs),
    License = case get_rdf_resource(Attrs) of
        undefined ->
            case extract_text(TC) of
                <<>> -> undefined;
                Text -> #imo_license{name = Text, lang = Lang}
            end;
        Uri ->
            Name = case extract_text(TC) of
                <<>> -> undefined;
                Text -> Text
            end,
            #imo_license{uri = Uri, name = Name, lang = Lang}
    end,
    case License of
        undefined -> Imo;
        _ -> Imo#imo_record{licenses = [License | Imo#imo_record.licenses]}
    end;

%% <dc:source>Source</dc:source> or <dc:source rdf:resource="..."/>
process_provided_cho_child(#xmlElement{name = 'dc:source', attributes = Attrs, content = TC}, Imo) ->
    case parse_text_uri_term(Attrs, TC) of
        skip -> Imo;
        Term -> Imo#imo_record{sources = [Term | Imo#imo_record.sources]}
    end;

%% <dc:relation>Related</dc:relation> or <dc:relation rdf:resource="..."/>
process_provided_cho_child(#xmlElement{name = 'dc:relation', attributes = Attrs, content = TC}, Imo) ->
    case parse_text_uri_term(Attrs, TC) of
        skip -> Imo;
        #imo_term{value = Val} ->
            Imo#imo_record{relations = [
                #imo_related_resource{value = Val}
                | Imo#imo_record.relations
            ]}
    end;

%% <dc:coverage>coverage</dc:coverage> or <dc:coverage rdf:resource="..."/>
process_provided_cho_child(#xmlElement{name = 'dc:coverage', attributes = Attrs, content = TC}, Imo) ->
    case parse_text_uri_term(Attrs, TC) of
        skip -> Imo;
        Term -> Imo#imo_record{coverage = [Term | Imo#imo_record.coverage]}
    end;

%% <dc:format>application/pdf</dc:format> or <dc:format rdf:resource="..."/>
process_provided_cho_child(#xmlElement{name = 'dc:format', attributes = Attrs, content = TC}, Imo) ->
    case parse_text_uri_term(Attrs, TC) of
        skip -> Imo;
        Term -> Imo#imo_record{formats = [Term | Imo#imo_record.formats]}
    end;

%% <dcterms:alternative> -> title with title_type = "AlternativeTitle"
process_provided_cho_child(#xmlElement{name = 'dcterms:alternative', attributes = Attrs, content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        Text ->
            Lang = get_attr_value('xml:lang', Attrs),
            Title = #imo_title{value = Text, lang = Lang, title_type = <<"AlternativeTitle">>},
            Imo#imo_record{titles = Imo#imo_record.titles ++ [Title]}
    end;

%% <dcterms:spatial>Warsaw</dcterms:spatial> or <dcterms:spatial rdf:resource="..."/>
process_provided_cho_child(#xmlElement{name = 'dcterms:spatial', attributes = Attrs, content = TC}, Imo) ->
    case parse_text_uri_term(Attrs, TC) of
        skip -> Imo;
        Term -> Imo#imo_record{spatial = [Term | Imo#imo_record.spatial]}
    end;

%% <dcterms:temporal>19th century</dcterms:temporal> or rdf:resource
process_provided_cho_child(#xmlElement{name = 'dcterms:temporal', attributes = Attrs, content = TC}, Imo) ->
    case parse_text_uri_term(Attrs, TC) of
        skip -> Imo;
        Term -> Imo#imo_record{temporal = [Term | Imo#imo_record.temporal]}
    end;

%% <dcterms:extent>13 cm 29 cm 40 cm</dcterms:extent>
%% Physical dimensions / size of the CHO.
process_provided_cho_child(#xmlElement{name = 'dcterms:extent', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V -> Imo#imo_record{extent = [V | Imo#imo_record.extent]}
    end;

%% <dcterms:medium rdf:resource="https://vocab.getty.edu/aat/300011845"/>
%% Material of the CHO. May be text or rdf:resource URI.
process_provided_cho_child(#xmlElement{name = 'dcterms:medium', attributes = Attrs, content = TC}, Imo) ->
    case parse_text_uri_term(Attrs, TC) of
        skip -> Imo;
        Term -> Imo#imo_record{medium = [Term | Imo#imo_record.medium]}
    end;

process_provided_cho_child(_, Imo) ->
    Imo.


%%%===================================================================
%%% Children of edm:WebResource -> #imo_digital_representation{}
%%%===================================================================

%% @private
%% Describes only the digital representation (e.g. a 3D scan) of the original object (the original object cannot be in digital form, e.g. a physical book),
-spec process_web_resource_child(term(), #imo_digital_representation{}) -> #imo_digital_representation{}.

%% <dc:description xml:lang="en">...</dc:description> inside WebResource
process_web_resource_child(#xmlElement{name = 'dc:description', attributes = Attrs, content = TC}, Rep) ->
    case extract_text(TC) of
        <<>> -> Rep;
        V ->
            Lang = get_attr_value('xml:lang', Attrs),
            Rep#imo_digital_representation{descriptions = [
                #imo_description{value = V, lang = Lang}
                | Rep#imo_digital_representation.descriptions
            ]}
    end;

%% <dc:type>PMG</dc:type> or <dc:type rdf:resource="..."/> - ignored.
%% In EDM, dc:type inside WebResource describes the type of digital object
%% (not a file format); encodingFormat should come from dc:format only.
process_web_resource_child(#xmlElement{name = 'dc:type'}, Rep) ->
    Rep;

%% <dc:format>application/3d-obj</dc:format> or rdf:resource
%% Some WebResources carry dc:format alongside dc:type.
process_web_resource_child(#xmlElement{name = 'dc:format', attributes = Attrs, content = TC}, Rep) ->
    case parse_text_uri_term(Attrs, TC) of
        skip -> Rep;
        Term -> Rep#imo_digital_representation{formats = [Term | Rep#imo_digital_representation.formats]}
    end;

%% <edm:rights rdf:resource="http://creativecommons.org/licenses/by-nc-nd/4.0/"/>
process_web_resource_child(#xmlElement{name = 'edm:rights', attributes = Attrs}, Rep) ->
    case get_rdf_resource(Attrs) of
        undefined -> Rep;
        Uri ->
            Rep#imo_digital_representation{rights = [
                #imo_rights{uri = Uri}
                | Rep#imo_digital_representation.rights
            ]}
    end;

%% <dc:rights>text</dc:rights> or <dc:rights rdf:resource="..."/>
process_web_resource_child(#xmlElement{name = 'dc:rights', attributes = Attrs, content = TC}, Rep) ->
    Lang = get_attr_value('xml:lang', Attrs),
    case get_rdf_resource(Attrs) of
        undefined ->
            case extract_text(TC) of
                <<>> -> Rep;
                V ->
                    Rep#imo_digital_representation{rights = [
                        #imo_rights{text = V, lang = Lang}
                        | Rep#imo_digital_representation.rights
                    ]}
            end;
        Uri ->
            Rep#imo_digital_representation{rights = [
                #imo_rights{uri = Uri, lang = Lang}
                | Rep#imo_digital_representation.rights
            ]}
    end;

%% <dc:creator>Andrzej0</dc:creator> - creator of the digital representation
process_web_resource_child(#xmlElement{name = 'dc:creator', attributes = Attrs, content = TC}, Rep) ->
    case parse_text_uri_agent(Attrs, TC) of
        skip -> Rep;
        Agent -> Rep#imo_digital_representation{creators = [Agent | Rep#imo_digital_representation.creators]}
    end;

%% <dc:identifier>60</dc:identifier> - internal ID of the digital object
process_web_resource_child(#xmlElement{name = 'dc:identifier', content = TC}, Rep) ->
    case extract_text(TC) of
        <<>> -> Rep;
        V ->
            Rep#imo_digital_representation{identifiers = [
                #imo_identifier{value = V} | Rep#imo_digital_representation.identifiers
            ]}
    end;

%% <dcterms:created>2020</dcterms:created> - digitisation date
process_web_resource_child(#xmlElement{name = 'dcterms:created', content = TC}, Rep) ->
    case extract_text(TC) of
        <<>> -> Rep;
        V -> Rep#imo_digital_representation{created = V}
    end;

%% <dcterms:extent>18.9 KB</dcterms:extent> - file size
process_web_resource_child(#xmlElement{name = 'dcterms:extent', content = TC}, Rep) ->
    case extract_text(TC) of
        <<>> -> Rep;
        V -> Rep#imo_digital_representation{extent = V}
    end;

%% <dcterms:isFormatOf rdf:resource="https://..."/> - link to raw data source
process_web_resource_child(#xmlElement{name = 'dcterms:isFormatOf', attributes = Attrs}, Rep) ->
    case get_rdf_resource(Attrs) of
        undefined -> Rep;
        Uri ->
            Rep#imo_digital_representation{is_format_of = [Uri | Rep#imo_digital_representation.is_format_of]}
    end;

%% <dcterms:isReferencedBy rdf:resource="https://..."/> - paradata / documentation URL
process_web_resource_child(#xmlElement{name = 'dcterms:isReferencedBy', attributes = Attrs}, Rep) ->
    case get_rdf_resource(Attrs) of
        undefined -> Rep;
        Uri ->
            Rep#imo_digital_representation{is_referenced_by = [Uri | Rep#imo_digital_representation.is_referenced_by]}
    end;

process_web_resource_child(_, Rep) ->
    Rep.


%%%===================================================================
%%% Aggregation relation map
%%%===================================================================

%% @private - first pass over rdf:RDF children: finds ore:Aggregation
%% and maps WebResource URIs to their semantic role.
%%   edm:isShownAt  -> web_page      (contextual landing page)
%%   edm:isShownBy  -> media_object  (direct content file)
%%   edm:object     -> (not mapped -- defaults to media_object)
-spec build_relation_map([term()]) -> map().
build_relation_map(Children) ->
    lists:foldl(fun
        (#xmlElement{name = 'ore:Aggregation', content = AggChildren}, Acc) ->
            lists:foldl(fun
                (#xmlElement{name = 'edm:isShownAt', attributes = Attrs}, A) ->
                    case get_rdf_resource(Attrs) of
                        undefined -> A;
                        Uri -> A#{Uri => web_page}
                    end;
                (#xmlElement{name = 'edm:isShownBy', attributes = Attrs}, A) ->
                    case get_rdf_resource(Attrs) of
                        undefined -> A;
                        Uri -> A#{Uri => media_object}
                    end;
                (_, A) -> A
            end, Acc, AggChildren);
        (_, Acc) -> Acc
    end, #{}, Children).


%%%===================================================================
%%% Children of ore:Aggregation
%%%===================================================================

%% @private
-spec process_aggregation_child(term(), #imo_record{}) -> #imo_record{}.

%% <edm:dataProvider>Europeana Foundation</edm:dataProvider>
process_aggregation_child(#xmlElement{name = 'edm:dataProvider', attributes = Attrs, content = TC}, Imo) ->
    case parse_text_uri_agent(Attrs, TC) of
        skip -> Imo;
        Agent ->
            Imo#imo_record{publishers = [
                Agent#imo_agent{name_type = <<"Organizational">>}
                | Imo#imo_record.publishers
            ]}
    end;

%% <edm:provider>Europeana Foundation</edm:provider>
process_aggregation_child(#xmlElement{name = 'edm:provider', attributes = Attrs, content = TC}, Imo) ->
    case parse_text_uri_agent(Attrs, TC) of
        skip -> Imo;
        Agent ->
            Imo#imo_record{publishers = [
                Agent#imo_agent{name_type = <<"Organizational">>}
                | Imo#imo_record.publishers
            ]}
    end;

%% <edm:rights rdf:resource="http://rightsstatements.org/vocab/NoC-OKLR/1.0/"/>
process_aggregation_child(#xmlElement{name = 'edm:rights', attributes = Attrs}, Imo) ->
    case get_rdf_resource(Attrs) of
        undefined -> Imo;
        Uri ->
            Imo#imo_record{rights = [
                #imo_rights{uri = Uri}
                | Imo#imo_record.rights
            ]}
    end;

process_aggregation_child(_, Imo) ->
    Imo.


